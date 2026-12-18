# Relaybox – Verbesserungsplan (Fable-Prüfung)

**Stand:** Commit `cebd387` (Branch `plan/fable-pruefung` = `feature/projekte-archivieren`: `main` + Projekte archivieren) · erstellt am 15.12.2026 · am selben Tag um eine Lücken-Runde ergänzt (RB-116 – RB-138, dazu Korrekturen an RB-10, RB-41, RB-53, RB-59, RB-86, RB-95, RB-103, RB-113, RB-114)

## Zusammenfassung

Geprüft wurden Kern (`Sources/RelayboxCore`), CLI und Cockpit (`Sources/rb`), Mac-App (`App/Mac`), Tests, CI und Doku – aus acht Blickwinkeln (Korrektheit, Daten & Sync, Linux, Sicherheit, CLI-UX, Cockpit-UX, GUI-UX, Barrierefreiheit/Doku). Jeder Befund wurde von einem zweiten Prüfer gegengeprüft; nur bestätigte Befunde stehen hier, mit eingearbeiteten Korrekturen. Doppelte Befunde verschiedener Blickwinkel sind zu einer Karte zusammengeführt (Herkunft: Anhang).

Die wichtigsten Ergebnisse:

- **Prüf-Ablauf verfälscht den Stand:** Eine abgestürzte Prüf-KI gilt als „Zurückgegeben“, ein gescheiterter KI-Start als „fertig (ungeprüft)“, ein altes „geprüft ✓“ überlebt neue Bau-Sitzungen, und ohne Terminal schließt `rb pruefen` trotz ausgeschalteter Automatik ab.
- **Geteilter Pool verliert Daten:** Nicht lesbare `projects.conf`/`organize.json` werden als leer behandelt und überschrieben; unlesbare Vorhaben verschwinden still; das Zusammenführen von Konfliktkopien wirft Beschreibung und Kriterien weg.
- **„Stand sichern“ kann schaden:** Zwei gleichnamige Rechner überschreiben sich, ein laufendes Zusammenführen wird mit Konfliktmarkern abgeschlossen, in Worktrees landet `backlog.md` im Repo.
- **Cockpit:** Eingefügter Text wird als Tastenbefehle ausgeführt (löscht Vorhaben), Rücktaste + Enter löscht, `f` wirkt auf eine nicht hervorgehobene Zeile.
- **Mac-App:** Mit offenem Inspektor ist das Fenster in Standardgröße kaputt; Karten sind ohne Maus nicht bedienbar; mehrere Aktionen wirken ohne Rückfrage oder Rückmeldung.
- Dazu viele kleinere Punkte zu Robustheit, Meldungen, Hilfe, Linux, Sicherheit des Pool-Eingangs und Doku.
- **Lücken-Runde (RB-116 – RB-138):** Die Prüf-KI Antigravity arbeitet im Druckmodus in einem **fremden Ordner**, wenn sie den Projektordner noch nicht kennt (RB-116, P1); Claude darf als Prüf-KI heute keine Tests ausführen, Antigravity alles (RB-118); `agy -i` ist jetzt im echten Lauf belegt. git-Aufrufe ins Netz haben keine Zeitgrenze, die App kein „Abbrechen“ (RB-117, RB-135). Die App liest den ganzen Pool auf dem Haupt-Thread (RB-125), `rb` wartet dabei stumm (RB-121). Das Archiv der App – der neue Teil dieses Branches – wurde erstmals im Fenster angesehen (RB-126 – RB-128). Rechnername, Projekte-Ordner und Terminal-Programm sind in der App nicht einstellbar (RB-122, RB-129, RB-134). Abnahme der App-Karten ohne Klick, App-Build in der CI und der Release-Ablauf fehlten (RB-124, RB-136 – RB-138).

## Hinweise für die Umsetzung

- Stapel für Stapel, Karten in der angegebenen Reihenfolge, **je Karte ein Commit** (`RB-<Nr>: …`). Keine parallelen Agenten auf denselben Dateien.
- Nach jedem Stapel: `swift test` (macOS), `docker run --rm -v "$PWD":/src:ro -w /src swift:6.0-jammy swift test --scratch-path /tmp/b` (Linux), bei Änderungen an `App/Mac`: `cd App && xcodegen generate && xcodebuild -project Relaybox.xcodeproj -scheme Relaybox build`.
- **Nie am echten Pool prüfen:** `rb` nur mit `RELAYBOX_POOL` und `RELAYBOX_PROJECTS` auf Temp-Ordner mit erfundenen Projekten starten; das Cockpit im Pseudo-Terminal (Python `pty`) treiben; die Mac-App als Debug-Build mit denselben Variablen starten und nur ihr Fenster aufnehmen. In der App nie den Pool in den Einstellungen ändern (das schreibt die echte Konfiguration).
- KI-CLIs für Abnahmen durch Attrappen ersetzen (kleines Skript namens `claude`/`codex` vorn im `PATH`, das seine Argumente protokolliert und eine vorgegebene Ausgabe/Exit-Code liefert). Achtung: `AIRunner.findBinary` sucht zusätzlich in festen Ordnern (`~/.local/bin`, `/opt/homebrew/bin` …).
- V- und B-Nummern teilen sich je Projekt einen Zähler (`V-2` kann `B-2` treffen) – in Abnahme-Skripten beachten.
- Zeilennummern beziehen sich auf den Stand oben; nach früheren Karten verschieben sie sich – am genannten Funktions-/Textanker orientieren.
- Belege (Protokolle, Fensterbilder) lagen bei der Prüfung unter `$BELEGE` = `/private/tmp/claude-503/s/244743342730/scratchpad/fable` (flüchtiger Ordner; die Karten zitieren das Wesentliche wörtlich). Rechnernamen in zitierten Ausgaben sind durch `<Rechner>` ersetzt. Die Belege der Lücken-Runde liegen unter `$BELEGE/luecken` (g2 Archiv-Bilder, g3 großer Pool, g4 Prüf-KI, g5 git-Netz, g6 Rechnername, g7 Update, g10 Terminal-Aufruf) – ebenso flüchtig.
- **Fensterbilder der Mac-App:** Stapel 4 beginnt mit RB-124 (Fensterbild-Skript im Repo, Startwerte ohne Klick). Vorher-Bilder erzeugt die umsetzende KI damit selbst, jeweils vor der Änderung – die Bilder der Prüfung sind nach einem Neustart weg.
- **Probeläufe mit echten KI-CLIs** (RB-116, RB-118) nur in einem Wegwerf-Repo unter dem Temp-Ordner – und bei `agy` erst, nachdem dieser Ordner dort interaktiv freigegeben wurde: Im Druckmodus arbeitet `agy` sonst in einem anderen, früher freigegebenen Projektordner des Rechners und legt dort Dateien an (so bei der Prüfung geschehen; die Datei wurde wieder entfernt).
- Push, PR und Release nur mit Freigabe des Eigentümers.

## Entscheidungen des Planers (aufgelöste Widersprüche)

1. **Ein Wort für Dateien:** Überall „geändert“ (`n geändert`, „keine offenen Änderungen“) statt „offen“, „ungesichert“ oder „alles gesichert“. Grund: gezählt werden nur nicht committete Dateien; „gesichert“ wäre bei lokalen, noch nicht übertragenen Commits falsch. „offen“ bleibt den Vorhaben vorbehalten.
2. **Cockpit ohne gewähltes Vorhaben:** einheitlich „Erst mit [Tab] ein Vorhaben auswählen.“ (nicht „markieren“ – das ist die Leertaste).
3. **Mac-App:** „Neu einlesen“ statt „Aktualisieren“ (grenzt sich von „Stand holen“ ab); Inspektor-Knopf „Ausarbeiten“ (kurz, passt in 340 pt) statt „Ausarbeiten & aufteilen“.
4. **Bau-KI ändern:** Ein dadurch unzulässiger Prüfer wird im selben Schritt umgestellt, gespeichert und mit einer `!`-Zeile gemeldet (statt nur beim Anzeigen still ersetzt).
5. **`rb install` unter Linux** wird tauglich gemacht (Kopie) und bleibt in README/Hilfe; die Gegenempfehlung „nicht bewerben“ entfällt.
6. **Altformat-Pool:** Die App übernimmt selbst (Knopf „In neuen Pool übernehmen …“); die Karte, die nur das Quoting des kopierten Terminal-Befehls reparierte, entfällt.
7. **iCloud-Platzhalter `.name.icloud`** werden nicht eigens erkannt: Mindestsystem ist macOS 15, dort liegen nicht geladene Dateien unter ihrem echten Namen und fallen in den Zweig „vorhanden, aber nicht lesbar“. **Abgelöst durch `docs/featureplan.md`, RF-1** (Platzhalter werden für jeden Dienst erkannt, bevor eine Datei geöffnet wird).
8. **Nummernvergabe** wirft nie wegen unlesbarer Dateien (sonst blockiert eine dauerhaft kaputte Datei das Projekt); doppelte Nummern heilt `renumberDuplicates`.
9. **Rechnername:** Der Punkt bleibt in `MACHINE=` erlaubt (bestehende gültige Namen behalten ihren Ref).
10. **`rb pruefen` ohne Antwortmöglichkeit:** Nur Dateiende (EOF) zählt als „keine Antwort“; `echo j | rb pruefen …` funktioniert weiter.
11. **Gleichnamige Rechner:** Erkennung über eine lokal gemerkte Commit-ID je Branch (nicht über „Objekt lokal unbekannt“ – das hebelt ein `rb sync` aus).
12. **Copilot:** Die Copilot-CLI kann mit Modellen mehrerer Hersteller laufen. Copilot prüft deshalb nie; für mit Copilot Gebautes verlangt `rb pruefen` die Angabe des Herstellers (`--entwickelt-mit`).
13. **Mac-App-Kürzel:** „Löschen widerrufen“ auf ⌥⌘Z (⌘Z bleibt Text-Undo); „Details schließen“ über Esc per `onExitCommand`, nicht als Menü-Kürzel.
14. **KI-Knöpfe der App** werden bei „keine KI gefunden“ nicht deaktiviert (die App sieht weniger Suchpfade als das Terminal).
15. **Prioritäten** gegenüber den Erstbefunden angepasst: Kreuz-Prüfung über alle Bau-KIs, Pool-Umzugs-Markierung, Projektpfad-Begrenzung und Karten-Bedienhilfen P1 → P2; libcurl, Reaktivieren-Adresse, `setPool`-Umgebung, Park-Rückfrage im Cockpit, Zeichenbreite P2 → P3.
16. **Prüf-KI im falschen Ordner (RB-116):** `rb` prüft nicht die Einstellungen fremder Programme, sondern lässt sich den Arbeitsordner von der Prüf-KI nennen und vergleicht ihn; fehlt die Angabe, zählt die Prüfung nicht.
17. **Rechte der Prüf-KI (RB-118):** Standard „darf Befehle ausführen“ – ein Urteil ohne Tests ist wenig wert; abschaltbar. Schalter gibt es nur für belegte KI-CLIs (`claude`, `agy`); `codex` und `copilot` bleiben unverändert, bis sie belegt sind.
18. **git ins Netz (RB-117):** Rückfragen im Terminal bleiben erlaubt (wer ein Kennwort eingeben muss, soll es können); Abhilfe sind der Projektname davor, eine großzügige Zeitgrenze und – in der App – „Abbrechen“ (RB-135). Kein Abbruch über git-eigene Mindestgeschwindigkeiten (bräche große, langsam startende Abrufe ab).
19. **Update-Abfrage (RB-131):** bleibt beim Start eingeschaltet, wird aber abschaltbar und läuft nie im Debug-/Testlauf; `rb` fragt nur auf `rb update` (RB-123).
20. **Rechnername ändern (RB-122):** Die gesicherten Stände ziehen auf den neuen Namen um (statt unter dem alten liegen zu bleiben); ein Name, unter dem schon Stände liegen, wird abgelehnt.
21. **„Antrieb“** bleibt als Name des Befehls `rb antriebe`; die Beschriftungen der vier Rollen lauten in App und Terminal gleich (RB-130).

## Bekannte Punkte – Stand nach der Lücken-Runde

- **iCloud-Platzhalter blockieren `rb` still:** Im echten iCloud nicht nachgestellt (das hieße, im iCloud-Ordner des Eigentümers zu arbeiten). Die Mechanik ist mit einem großen Test-Pool belegt: `rb status` 52,6 s ohne Ausgabe; die Mac-App liest denselben Pool vollständig auf dem Haupt-Thread. Karten: RB-121 (Hinweiszeile in `rb`), RB-125 (App lädt im Hintergrund, „Lade Pool …“); Folgen unlesbarer Dateien RB-6, RB-7, RB-8; Doku RB-113.
- **`rb pruefen` nicht-interaktiv – reichen die Rechte für „Tests ausführen“?** Belegt für `claude` 2.1.348 (nein: führt ohne Schalter keinen Befehl aus) und `agy` 1.5.31 (ja: führt ohne Rückfrage aus und schreibt). Karte: RB-118. Für `codex` und `copilot` weiter **nicht belegt** (auf dem Prüfrechner nicht installiert). Dabei gefunden: `agy -p` arbeitet in einem fremden Ordner, wenn es den Projektordner nicht kennt – RB-116.
- **`agy -i <prompt>`:** im echten Lauf belegt (`agy` 1.5.31, Pseudo-Terminal): In einem bei `agy` freigegebenen Ordner beantwortet `agy -i "Antworte nur mit dem Wort HALLO-RELAYBOX …"` den Auftrag („HALLO-RELAYBOX“) und bleibt danach mit Eingabezeile in der Sitzung. In einem neuen Ordner zeigt es zuerst „Accessing workspace: <Ordner> – Do you trust the contents of this project?“ mit „Yes, I trust this folder“ / „No, exit“. Keine Karte nötig; `copilot -i` bleibt unbelegt (nicht installiert).
- **Versionsnummer doppelt** (`RBMain.version`, `MARKETING_VERSION`): RB-137 legt sie in den Kern und vergleicht per Test; RB-114 hält die Regel fest; RB-138 prüft sie vor einem Release.
- **Copilot und Gemini-Modelle:** RB-19 (unverändert).

## Geprüft, kein Befund

Damit diese Punkte nicht erneut geprüft werden:

- **Shell-/AppleScript-Quoting beim Start von `rb` aus der App** (`RelayboxStore.runRB`, `App/Mac/RelayboxStore.swift:497-526`): hält. Acht Projektnamen mit `'`, `"`, `\`, `$HOME`, Backticks, `$(…)`, `;`/`&&`/`|`, Zeilenumbruch, Tab und Umlauten kamen unverändert als ein Argument an (Zeichenkette per `osascript -e 'return "…"'` zurückgeholt, per `zsh -c` zerlegt; kein Terminal gestartet). RB-120 sichert das nur noch mit Tests ab.
- **Fenstersuche des Menüleisten-Eintrags** (`RelayboxApp.swift:35`): Das Hauptfenster trägt die Kennung `main` (zur Laufzeit ausgelesen). Der Eintrag selbst ist RB-132.
- **`RelayboxStore.reactivate` kehrt bei belegter App still zurück** (`RelayboxStore.swift:301`): heute nicht erreichbar, weil der Knopf dann gesperrt ist (`ArchiveView.swift:145`). Mit dem Dialog aus RB-95 wird es erreichbar – dort ergänzt.
- **Archivieren-Blatt und Fehlerdialog** der App (Bilder `$BELEGE/luecken/g2/archivieren-blatt.png`, `archivieren-fehler.png`): Texte vollständig, umbrechend, „Abbrechen“ auf Esc; kein Befund.

## Stapel-Übersicht

| Stapel | Karten | P1 | P2 | P3 | Summe |
|---|---|---:|---:|---:|---:|
| Stapel 1 – Fehler & Datenverlust (P1) | RB-1 – RB-17, RB-116 | 18 | 0 | 0 | 18 |
| Stapel 2 – Kern- & CLI-Robustheit | RB-18 – RB-47, RB-117 – RB-120 | 0 | 24 | 10 | 34 |
| Stapel 3 – CLI- & Cockpit-UX | RB-48 – RB-82, RB-121 – RB-123 | 0 | 20 | 18 | 38 |
| Stapel 4 – Mac-App: Bedienung & Barrierefreiheit | RB-124 (zuerst), RB-83 – RB-107, RB-125 – RB-135 | 0 | 26 | 11 | 37 |
| Stapel 5 – Doku & CI | RB-108 – RB-115, RB-136 – RB-138 | 0 | 6 | 5 | 11 |
| **Gesamt** | RB-1 – RB-138 | 18 | 76 | 44 | 138 |

Die Karten RB-116 – RB-138 stammen aus der Lücken-Runde und stehen jeweils am Ende ihres Stapels (Ausnahme RB-124). Sie werden nach den älteren Karten des Stapels umgesetzt; wo eine ältere Karte auf sie verweist, ist das dort vermerkt.

---

## Stapel 1 – Fehler & Datenverlust (P1)

### RB-1 · Abgestürzte oder fehlende Prüf-KI darf nicht als „Zurückgegeben“ gelten
- **Priorität:** P1
- **Bereich:** CLI
- **Problem:** `reviewAndMerge` (`Sources/rb/WorkflowCommands.swift:502-533`) wertet jeden nicht sauberen Lauf der Prüf-KI (Exit ≠ 0, CLI fehlt = 127, Anmeldung abgelaufen, Abbruch) wie ein Urteil: `passed = res.ok && verdict.passed`, der else-Zweig schreibt immer `[pruefung:zurueck:<ki>] Kein klares Ergebnis der Prüfung` und setzt die Stufe auf Bauen – auch bei einem Vorhaben, das schon Fertig war. Beleg (Attrappen-CLI, Test-Pool): `rb fertig V-1`, dann `FAKE_EXIT=1 rb pruefen V-1 --entwickelt-mit claude` → „✗ ChatGPT (Codex) ist nicht sauber durchgelaufen (Code 1).“ / „✗ V-1: Zurückgegeben von codex.“; `rb ideen`: „Bauen (1)  V-1 Regenmenge pro Stunde anzeigen [✗ codex]“.
- **Ziel:** Drei Ausgänge: bestanden, zurückgegeben, nicht gelaufen. Bei „nicht gelaufen“ (Exit ≠ 0 **oder** keine gültige `ERGEBNIS:`-Zeile) wird am Vorhaben nichts geändert, Exit-Code 1, Meldung auf stderr:
  - Exit ≠ 0: „Prüfung nicht durchgeführt: <KI-Name> ist nicht sauber durchgelaufen (Code <n>). <erste Fehlerzeile>“
  - Exit 0 ohne Ergebniszeile: „Prüfung ohne Ergebnis: <KI-Name> hat keine Zeile „ERGEBNIS: OK“ oder „ERGEBNIS: ZURUECK“ geliefert. <Tag> bleibt unverändert.“ (ohne Vorhaben-Nummer entfällt der letzte Satz)
  - Vor dem Start, wenn die Prüf-KI nicht installiert ist: „<KI-Name> (`<binary>`) ist auf diesem Rechner nicht installiert. Andere Prüf-KI wählen: rb pruefen <Tag> --mit <erlaubte, installierte>“ (Exit 1, nichts geschrieben).
- **Umsetzung:**
  1. `Sources/RelayboxCore/DriveRules.swift`, `ReviewVerdict`: `public enum Outcome: Sendable, Equatable { case passed, rejected, unclear }` und gespeichertes Feld `outcome`; `parse` liefert `.unclear`, wenn keine `ERGEBNIS:`-Zeile da ist oder das Wort danach weder `OK` noch `ZURUECK`/`ZURÜCK` ist. `passed` wird abgeleitet (`outcome == .passed`). Den bisherigen Initialisierer `ReviewVerdict(passed:summary:)` erhalten (bildet `passed ? .passed : .rejected`), damit bestehende Vergleiche kompilieren.
  2. `WorkflowCommands.reviewAndMerge`: vor `AIRunner.runPrompt` `AIRunner.findBinary(reviewer.binaryName)` prüfen und mit der Meldung oben abbrechen (`return 1`).
  3. Nach dem Lauf: `if !res.ok || verdict.outcome == .unclear` → passende Meldung, `return 1`, kein `pool.update`.
  4. Nur `.rejected` schreibt `[pruefung:zurueck:…]` und setzt `.build`; `.passed` wie bisher.
- **Tests & Abnahme:** `Tests/RelayboxCoreTests/PoolAndSyncTests.swift` (Prüf-Urteil, Z. 76-86): `ReviewVerdict.parse("")`, `parse("Text ohne Ergebnis")`, `parse("ERGEBNIS: vielleicht")` → `.unclear`; die Gleichheitsvergleiche in Z. 83-85 an das neue Feld anpassen. Abnahme: Attrappen-`codex` mit Exit 1, `rb pruefen V-1 --entwickelt-mit claude --mit codex` → Vorhaben-JSON byte-gleich, Exit 1; Attrappe mit Exit 0 ohne Ergebniszeile → ebenso.
- **Risiken / Abhängigkeiten:** Die Mac-App startet `rb pruefen` im Terminal und ist nicht betroffen. RB-20 und RB-54 ändern dieselbe Funktion – danach umsetzen. RB-116 ergänzt später einen weiteren Fall „nicht gelaufen“ (Prüf-KI im falschen Ordner).

### RB-2 · Gescheiterter KI-Start darf das Vorhaben nicht nach „Bauen“ schieben und als „fertig (ungeprüft)“ markieren
- **Priorität:** P1
- **Bereich:** CLI
- **Problem:** `launchAI` (`Sources/rb/WorkflowCommands.swift:284-385`) setzt Stufe Bauen und schreibt `[entwickelt-mit:<ki>] Sitzung gestartet` **vor** dem Start (:332-338) und wertet den Rückgabecode nicht aus (:357). Startet die KI nicht, folgt trotzdem „wie weiter?“; Enter oder Dateiende wählt `[1]` und schreibt `[ungeprueft] Fertig gebaut mit …`. Eine ausdrücklich genannte KI (`rb codex …`) wird nicht gegen die installierten geprüft (:284-285). Beleg: `FAKE_EXIT=1 rb claude B-2 </dev/null` → „✓ B-2 als fertig (ungeprüft) markiert.“; `rb ideen`: „Bauen (2)  B-2 Luftdruck zeigt nach dem Aufwachen null [? ungeprüft]“.
- **Ziel:** (1) Eine ausdrücklich gewählte, nicht installierte KI bricht vor jeder Änderung ab: „<KI-Name> (`<binary>`) ist auf diesem Rechner nicht installiert.“ (Exit 1). (2) Konnte der Prozess nicht gestartet werden (Code 126/127 oder Spawn-Fehler), werden Stufe und Notiz zurückgenommen: „<KI-Name> konnte nicht gestartet werden – <Tag> bleibt unverändert.“ (Exit = Code), ohne „wie weiter?“. (3) Die Frage „wie weiter?“ antwortet bei Dateiende mit `[3] Noch in Arbeit lassen` statt `[1]`. Bewusst unverändert: Endet eine gestartete KI sofort mit Exit 1, bleiben Stufe Bauen und die `[entwickelt-mit]`-Notiz stehen (nur kein `[ungeprueft]` mehr bei EOF).
- **Umsetzung:**
  1. `launchAI`: nach Bestimmung von `chosenKind` `guard installed.contains(chosenKind)` mit Meldung (1), `return 1`.
  2. Vor dem `pool.update` (:334) alte Stufe (`picked.stage`) und die ID der neuen Notiz merken.
  3. `AIRunner.launchInteractive`/`spawnInteractive`: bei gescheitertem `posix_spawn` (`status != 0`) einheitlich 126 zurückgeben (heute errno-Werte wie 2/13).
  4. Nach `launchInteractive`: bei `code == 126 || code == 127` per `pool.update` die Notiz mit der gemerkten ID entfernen, Stufe zurücksetzen, `syncBacklogFile`, Meldung (2), `return code`.
  5. `Sources/rb/TerminalUI.swift`, `UI.ask`: optionaler Parameter `eofValue: String? = nil`; bei `readLine() == nil` diesen Wert liefern (sonst wie bisher den Standard). In :376 `eofValue: "3"` übergeben.
- **Tests & Abnahme:** `rb` hat kein Test-Target; Abnahme per Skript auf dem Test-Pool: (a) `rb agy V-1` ohne `agy` in `PATH` und festen Suchordnern → Vorhaben-JSON unverändert, Exit 1; (b) Attrappen-`claude` mit Exit 0, `rb claude V-1 </dev/null` → keine `[ungeprueft]`-Notiz, Stufe Bauen.
- **Risiken / Abhängigkeiten:** Exit 126 ist praktisch nur über einen Wettlauf erreichbar (der Projektordner wird vorher geprüft); Schritt 4 ist Absicherung. Vor RB-3 umsetzen.

### RB-3 · Abzeichen „geprüft ✓“ erlischt, sobald danach weitergebaut wird
- **Priorität:** P1
- **Bereich:** Kern
- **Problem:** `WorkItem.reviewBadge` (`Sources/RelayboxCore/Models.swift:130-147`) sucht rückwärts nur `[pruefung:ok:`, `[pruefung:zurueck:`, `[ungeprueft]`. Eine spätere Notiz `[entwickelt-mit:…] Sitzung gestartet` hebt ein altes Urteil nicht auf. Beleg: nach bestandener Prüfung `printf '3\n' | rb claude V-1` → `rb ideen`: „Bauen (1)  V-1 Regenmenge pro Stunde anzeigen [✓ codex]“ – für Code, den niemand geprüft hat; `rb fertig` schließt dann mit grünem Haken ab.
- **Ziel:** Eine `[entwickelt-mit:`-Notiz, die jünger ist als das letzte Urteil, macht es ungültig: `reviewBadge` liefert `.unreviewed`, wenn davor ein Urteil oder `[ungeprueft]` existiert (Anzeige wie heute: CLI „[? ungeprüft]“, backlog.md „[ungeprüft]“), sonst `.none`.
- **Umsetzung:**
  1. `reviewBadge`: in der Rückwärtsschleife `sawNewerSession` setzen, sobald eine Notiz mit `hasPrefix("[entwickelt-mit:")` gesehen wurde (Präfix-Prüfung wie bei den anderen Marken, nicht `range(of:)`, damit eine freie Notiz, die den Text nur zitiert, nichts aufhebt).
  2. Trifft die Schleife danach auf `[pruefung:ok:` / `[pruefung:zurueck:` / `[ungeprueft]` und `sawNewerSession` ist wahr → `return .unreviewed`.
  3. Aufrufer (CLI `printRow`, `showItem`, `formatItemLine`, App-Karten) bleiben unverändert.
- **Tests & Abnahme:** `Tests/RelayboxCoreTests/RelayboxCoreTests.swift` (Prüf-Badges): ok → `.passed`; ok + spätere entwickelt-mit → `.unreviewed`; nur entwickelt-mit → `.none`; entwickelt-mit + ungeprueft → `.unreviewed`; zurueck + entwickelt-mit → `.unreviewed`; ok + entwickelt-mit + ok → `.passed`; freie Notiz „siehe [entwickelt-mit:x]“ nach ok → `.passed`.
- **Risiken / Abhängigkeiten:** Ein zurückgegebenes Vorhaben zeigt nach dem nächsten Sitzungsstart „ungeprüft“ statt „✗“ – gewollt, der Grund bleibt in den Notizen. Nach RB-2 umsetzen (sonst entwertet auch ein gescheiterter Start ein Urteil).

### RB-4 · `rb pruefen` schließt ohne Antwortmöglichkeit nicht mehr automatisch ab
- **Priorität:** P1
- **Bereich:** CLI
- **Problem:** Nach bestandener Prüfung fragt `reviewAndMerge` „Prüfung bestanden – <Tag> jetzt als Fertig markieren? [J/n]“ (Standard Ja). `UI.confirm` (`Sources/rb/TerminalUI.swift:72-85`) liefert bei Dateiende den Standard – das Vorhaben wird Fertig, obwohl weder `--auto` noch „Auto-Merge bei Grün“ gesetzt ist. Beleg: „Auto-Merge bei Grün    aus“, `rb pruefen V-1 </dev/null` → „… ✓ V-1: Zweitprüfung bestanden (codex).“; `rb show V-1`: „wetterstation · Fertig“.
- **Ziel:** Kommt auf die Frage Dateiende (EOF), bleibt das Vorhaben in seiner Stufe; die Notiz `[pruefung:ok:…]` wird geschrieben. Meldungen: mit Abschluss „✓ <Tag>: Zweitprüfung bestanden (<ki>) – als Fertig markiert.“; ohne Abschluss „✓ <Tag>: Zweitprüfung bestanden (<ki>).“ und, wenn das Vorhaben nicht schon Fertig ist, Zusatzzeile „<Tag> bleibt in „<Stufe>“ – abschließen mit: rb fertig <Tag>“. Nur `--auto` oder die Einstellung schließen ohne Rückfrage ab. Eine per Pipe gelieferte Antwort (`echo j | …`) gilt weiter.
- **Umsetzung:**
  1. `UI.confirm`: Parameter `onEOF: Bool? = nil`; `readLine()` selbst auswerten, bei `nil` → `onEOF ?? defaultYes`.
  2. `reviewAndMerge` (Frage bei :524): `UI.confirm(…, defaultYes: true, onEOF: false)`.
  3. Meldungen (:530) abhängig von `shouldFinish` und der tatsächlichen Stufe wie im Ziel.
  4. `README.md`, Zeile zu `rb pruefen`: „(--auto: bei bestandener Prüfung gleich als Fertig markieren; ohne Terminal wird nie ungefragt abgeschlossen)“.
- **Tests & Abnahme:** Skript mit Attrappen-`codex` („ERGEBNIS: OK passt“): `rb pruefen V-1 </dev/null` → Stufe unverändert, Notiz vorhanden, Exit 0; `rb pruefen V-1 --auto </dev/null` → Fertig; `echo j | rb pruefen V-1` → Fertig.
- **Risiken / Abhängigkeiten:** Skripte, die sich auf das stille Ja verließen, brauchen `--auto`. Die App startet `rb pruefen` in Terminal.app und ist nicht betroffen. Gleiche Funktion wie RB-1.

### RB-5 · `.relaybox/backlog.md` zählt nie als Änderung – auch in Worktrees und Submodulen
- **Priorität:** P1
- **Bereich:** Kern
- **Problem:** `syncBacklogFile` (`Sources/RelayboxCore/TaskPool.swift:453-461`) trägt die Ausnahme nur ein, wenn `<Projekt>/.git/info` ein Ordner ist. In einer weiteren Arbeitskopie (`git worktree`, `.git` ist eine Datei – `GitSync.isGitProject`, `GitSync.swift:34-39`, lässt das zu) oder einem Submodul fehlt sie. Beleg (Projekt als Worktree): `git status --short` → „?? .relaybox/“; `rb sync demo` → „! demo: Offene lokale Änderungen – bitte erst mit `rb park` sichern.“ (dauerhaft); `rb park demo` → Commit „relaybox: Stand gesichert (…)“ mit „.relaybox/backlog.md | 9 +++++++++“; der zweite Rechner spult darauf vor, ab dann ist die Datei überall versioniert und jede Backlog-Änderung macht das Projekt „offen“.
- **Ziel:** Die Ausnahmezeile steht in der Datei, die git für diese Arbeitskopie liest (`git rev-parse --git-path info/exclude`; bei Worktrees die gemeinsame `<haupt>/.git/info/exclude`). Zusätzlich zählt der Spiegel nie als offene Änderung, auch wenn er durch den Fehler schon versioniert wurde: `park` nimmt ihn nicht mit, `sync` und die Zählung ignorieren ihn.
- **Umsetzung:**
  1. `TaskPool.syncBacklogFile` (unter `#if !os(iOS)` wie `runGit`): Steht die Zeile schon in `projectDir/.git/info/exclude`, nichts tun. Sonst `GitSync.runGit(["rev-parse", "--git-path", "info/exclude"], cwd: projectDir)`; bei Erfolg die (ggf. relative) Ausgabe gegen `projectDir` auflösen, Elternordner mit `createDirectory(withIntermediateDirectories: true)` anlegen und die Zeile `.relaybox/backlog.md` anhängen, falls sie fehlt. Scheitert der Aufruf (kein git/kein Repo): bisheriges Verhalten (nur wenn `.git/info` existiert) – keinen `.git/info`-Ordner in Nicht-git-Ordnern anlegen.
  2. `GitSync.gitDirtyCount` (`GitSync.swift:47-52`): `status --porcelain` um die Pathspec `-- . ':(exclude).relaybox/backlog.md'` ergänzen.
  3. `GitSync.park` (:148): `git add -A -- . ':(exclude).relaybox/backlog.md'`.
  4. `GitSync.sync`: vor `merge --ff-only` eine lokal geänderte, versionierte `backlog.md` zurücksetzen (`git checkout -- .relaybox/backlog.md`, nur wenn `git ls-files --error-unmatch .relaybox/backlog.md` gelingt).
  5. Änderungsliste/README: Hinweis für bereits betroffene Repos: `git rm --cached .relaybox/backlog.md`.
- **Tests & Abnahme:** `PoolAndSyncTests`: (1) `testBacklogMirrorIsExcludedInWorktree`: Repo + `git worktree add`, `syncBacklogFile` für den Worktree → `gitDirtyCount == 0`, Zeile steht in der von `--git-path` gemeldeten Datei; (2) Normalfall (Ordner-`.git`); (3) Ordner ohne git: Datei geschrieben, kein `.git/` entstanden; (4) Repo mit versionierter, lokal geänderter `backlog.md` → `gitDirtyCount == 0`, `park` erzeugt keinen Commit, `sync` läuft durch.
- **Risiken / Abhängigkeiten:** Die Zeile gilt damit für Hauptordner und alle Worktrees (gewollt). RB-27 ändert dieselben Stellen (`dirtyState`) – Pathspec dort übernehmen.

### RB-6 · Nicht lesbare `projects.conf` wird nicht mehr als leere Liste überschrieben
- **Priorität:** P1
- **Bereich:** Kern
- **Problem:** `TaskPool.loadProjects()` (`Sources/RelayboxCore/TaskPool.swift:51-54`) liefert bei jedem Lesefehler `[]`; `addProject`/`removeProject` (:110-129) schreiben damit die ganze Datei neu. Auslöser: Rechte, offline nicht ladbare (dataless) Datei im Sync-Ordner, kein gültiges UTF-8. Beleg: `chmod 000 projects.conf` (3 Projekte), `rb projekt add …/neu` → „✓ Projekt neu hinzugefügt“, Datei enthält danach nur noch `neu\t-`.
- **Ziel:** „Datei fehlt“ (leere Liste ist richtig) und „Datei da, aber nicht lesbar“ werden unterschieden. Im zweiten Fall schreibt Relaybox nie. Fehlertext (CLI stderr, App über `localizedDescription`): „Die Projektliste im Pool lässt sich gerade nicht lesen (<Grund>) – es wurde nichts geändert. Ist der Sync-Ordner fertig geladen? Dann nochmal.“ `rb status` zeigt dann statt „Noch keine Projekte eingerichtet.“: „Die Projektliste im Pool lässt sich gerade nicht lesen (<Grund>). Ist der Sync-Ordner fertig geladen?“ (Exit 1).
- **Umsetzung:**
  1. `TaskPool.swift`: `public func readProjects() throws -> [ProjectEntry]` – existiert `projects.conf` nicht → `[]`; sonst `try String(contentsOf:encoding:)`, Fehler als `PoolError.unreadable("projects.conf", <Grund>)` weiterreichen.
  2. `PoolError` um `.unreadable(String, String)` mit dem Text oben erweitern.
  3. `addProject` und `removeProject` nutzen `try readProjects()`.
  4. `loadProjects()` bleibt nicht werfende Hülle (`(try? readProjects()) ?? []`); zusätzlich `public func projectsProblem() -> String?` (Fehlertext oder nil).
  5. `Sources/rb/WorkflowCommands.swift`, `status` (ca. Z. 130): bei `projectsProblem() != nil` den Satz mit `UI.err` ausgeben, `return 1`.
  6. `App/Mac/RelayboxStore.swift`, `reloadPool` (Z. 81): das Problem in einer Eigenschaft merken und nur beim Wechsel des Zustands (nil → Text) einmal als Toast zeigen (`reloadPool` läuft nach jeder Änderung).
- **Tests & Abnahme:** `PoolAndSyncTests`: (1) Datei mit 2 Einträgen, per `FileManager.setAttributes` auf 000 (im tearDown zurück; bei `getuid() == 0` überspringen) → `addProject` wirft, Inhalt danach unverändert; (2) Datei mit ungültigem UTF-8 → wirft; (3) leerer Pool → `addProject` legt die Datei an. Abnahme: Reproduktion oben endet mit Fehler und unveränderter Datei.
- **Risiken / Abhängigkeiten:** Eine abgeschnittene, aber lesbare Datei wird weiter teilweise gelesen (nicht Teil dieser Karte). `ProjectArchive.swift:399-403` fängt den neuen Fehler von `removeProject` bereits im `report.problem`-Zweig. Grundlage für RB-23.

### RB-7 · `organize.json`: unlesbare Datei oder unbekannter Wert setzt Kategorien und KI-Rollen nicht mehr zurück
- **Priorität:** P1
- **Bereich:** Kern
- **Problem:** (a) Ist `organize.json` abgeschnitten/kein JSON, liefert `loadOrganization()` Standardwerte und `saveOrganization` (`Sources/RelayboxCore/TaskPool.swift:133-153`) startet den Merge bei `[:]` – alle Kategorien weg. (b) Ein einziger unbekannter KI-Name oder fehlender Schlüssel in `cli` lässt das ganze `cli` auf Standard fallen (`Models.swift:205-209`); das nächste Speichern schreibt das fest. Beleg: `"review":"gemini3"`, `"autoMergeAfterGreenReview":true`; `rb antriebe setzen bauen claude` → „✓ Antriebe gespeichert.“, danach `review: codex`, `autoMergeAfterGreenReview: false`. Abgeschnittene Datei: derselbe Befehl → danach `"categories" : [ ]`.
- **Ziel:** (1) Existiert `organize.json`, ist aber kein lesbares JSON-Objekt, wird nicht geschrieben: „Die Einstellungen im Pool (organize.json) lassen sich gerade nicht lesen – es wurde nichts geändert. Ist der Sync-Ordner fertig geladen? Dann nochmal.“ (2) `cli` wird Feld für Feld gelesen; ein unbekannter/fehlender Wert fällt nur für dieses Feld auf den Standard. (3) Beim Speichern werden in `cli` nur die Schlüssel überschrieben, deren Wert sich gegenüber dem gerade Gelesenen geändert hat; ein fremder Rohwert bleibt stehen, bis genau diese Rolle neu gesetzt wird.
- **Umsetzung:**
  1. `Sources/RelayboxCore/DriveRules.swift`, `CLIDriveConfig`: eigenes `init(from:)` mit `try? decodeIfPresent` je Feld (Standard aus `CLIDriveConfig()`), das am Ende über den normalen Initialisierer geht (Z. 106-118: `defaultReviewer`, `sanitizedDesignDrive`), damit Kreuz-Prüfungs- und Design-Regel gelten. Encoding unverändert.
  2. `TaskPool.swift`: `PoolError.unreadable(String, String)` (falls RB-6 noch fehlt, hier anlegen) mit obigem Text für `organize.json`.
  3. Neue `public func updateOrganization(_ change: (inout Organization) -> Void) throws`: Rohdaten lesen; Datei fehlt → `raw = [:]`; vorhanden, aber nicht als `[String: Any]` parsebar → werfen; `before = decode(raw)`, `after = before; change(&after)`; `categories` nur schreiben, wenn geändert; in `raw["cli"]` (Dictionary, fremde Unterschlüssel bleiben) nur die Felder setzen, die sich zwischen `before.cli` und `after.cli` unterscheiden; atomar schreiben.
  4. `saveOrganization(_:)` bleibt, wirft aber ebenfalls bei unparsebarer vorhandener Datei.
  5. Aufrufer auf `updateOrganization` umstellen: `TaskPool.removeProject` (:124-128), `Sources/rb/WorkflowCommands.swift` `antriebe setzen` (ca. :561-598), `ProjectArchive.swift:593-608`, `LegacyPoolImport.swift:83-93`.
- **Tests & Abnahme:** `PoolAndSyncTests` neben „fremde Schlüssel bleiben“ (Z. 57-72): (1) `cli.review = "gemini3"`, `autoMergeAfterGreenReview = true` → `loadOrganization().cli.autoMergeAfterGreenReview == true`; nach `updateOrganization { $0.cli.plan = .codex }` steht in der Rohdatei weiter `"review":"gemini3"` und `true`. (Ändert man `develop`, darf sich `review` regelbedingt mitändern und wird dann mitgeschrieben – eigener Testfall.) (2) abgeschnittene Datei → `updateOrganization` und `saveOrganization` werfen, Bytes unverändert. (3) fehlende Datei → wird angelegt.
- **Risiken / Abhängigkeiten:** `effectiveReview` erzwingt weiter die Kreuz-Prüfung. Voraussetzung für RB-22; RB-21 nutzt `updateOrganization`.

### RB-8 · Nicht lesbare Vorhaben-Dateien verschwinden nicht mehr still
- **Priorität:** P1
- **Bereich:** Kern
- **Problem:** `WorkItem` hat synthetisiertes `Codable` (`Sources/RelayboxCore/Models.swift:66-80`): fehlt ein Schlüssel oder steht in `stage` ein unbekannter Wert (neuere Fassung auf anderem Rechner, halb synchronisierte Datei), überspringt `loadItems` (`TaskPool.swift:157-170`) die Datei kommentarlos; `nextNumber` (:204-207) zählt sie nicht mit. Beleg: bei V-2 `"stage":"review"` gesetzt → `rb ideen --alle` zeigt „rezeptbuch (1)“ statt 2, kein Hinweis; `rb -p rezeptbuch neu "…"` → „✓ V-2 angelegt“; nach Zurücksetzen listet `rb ideen` zweimal `V-2` (bis `renumberDuplicates` beim nächsten Anlegen/`rb sync` das jüngere umnummeriert).
- **Ziel:** (1) Vorhaben werden tolerant gelesen: Pflicht sind nur `id` und `title`; alles andere bekommt Standardwerte (`stage` über `Stage.normalized`, unbekannt → Bauen; `details` "", Listen leer, `isBug`/`isDiscarded` false, `created`/`updated` = Änderungsdatum der Datei). (2) Was sich trotzdem nicht lesen lässt, wird gezählt: `rb status` zeigt unter der Projektzeile „  ! <n> Vorhaben-Datei(en) nicht lesbar (noch nicht fertig synchronisiert?)“; die App zeigt einmal je Änderung den Toast „<n> Vorhaben im Pool sind gerade nicht lesbar (noch nicht fertig synchronisiert?).“ (3) `nextNumber` zählt Nummern aus unlesbaren Dateien nachsichtig mit, wirft aber nie.
- **Umsetzung:**
  1. `Models.swift`: `WorkItem.init(from:)` von Hand mit `decodeIfPresent` je Feld; `stage` als String lesen und `Stage.normalized` anwenden; `Criterion`/`ItemNote` ebenso tolerant (`checked` false, `machine` ""). Dasselbe für `Feature` (Pflicht `id`, `title`, `project`). Encoding unverändert.
  2. `TaskPool.swift`: `public struct ItemScan { public var items: [WorkItem]; public var unreadable: [String]; public var looseNumbers: [Int] }` und `public func scanItems(project:) -> ItemScan` (Dekodierfehler → `unreadable`; `number` per `JSONSerialization` nachsichtig in `looseNumbers`). `loadItems` = `scanItems(…).items`.
  3. `nextNumber(in:)`: Maximum über `items` und `looseNumbers`.
  4. `Sources/rb/WorkflowCommands.swift`, `status` (ca. Z. 137): `scanItems` nutzen, Warnzeile ausgeben.
  5. `App/Mac/RelayboxStore.swift`, `reloadPool`: Summe der unlesbaren Dateien merken; Toast nur, wenn sich die Zahl ändert und > 0 ist.
- **Tests & Abnahme:** `PoolAndSyncTests`: (1) Datei mit `stage: "review"`, ohne `criteria`/`isDiscarded` → geladen, Stufe Bauen; (2) kaputte Datei mit erkennbarem `"number": 7` → `scanItems.unreadable.count == 1`, `createItem` vergibt 8; (3) 0-Byte-Datei → `createItem` funktioniert weiter; (4) Speichern eines tolerant gelesenen Vorhabens schreibt alle Felder. Abnahme: Reproduktion zeigt weiter 2 Vorhaben und vergibt V-3.
- **Risiken / Abhängigkeiten:** Wird ein Vorhaben mit fremder Stufe hier gespeichert, geht die fremde Stufe verloren (besser als das ganze Vorhaben). RB-12 ändert ebenfalls `loadItems`.

### RB-9 · Zusammenführen von Konfliktkopien verliert weder Beschreibung noch Kriterien
- **Priorität:** P1
- **Bereich:** Kern
- **Problem:** `TaskPool.merge` (`Sources/RelayboxCore/TaskPool.swift:174-194`) lässt die Kopie mit neuerem `updated` für alle Felder gewinnen und übernimmt vom Verlierer nur Notizen und Anhänge; das nächste Speichern löscht die Konfliktkopie (`removeConflictCopies`, :258-267). Beleg: `<id>.json` mit „Lange Beschreibung von Rechner A …“ und 2 Kriterien (updated 22:00:00), `<id>.sync-conflict-…json` nur mit `stage: build` (22:00:05): `rb show V-1` zeigt weder Beschreibung noch Kriterien; nach `rb fertig V-1` ist die Kopie gelöscht, `grep -c "Lange Beschreibung"` = 0.
- **Ziel:** (1) Kriterien werden über ihre `id` vereinigt (Reihenfolge des Gewinners, fehlende des Verlierers hinten; bei gleicher id Text des Gewinners, `checked`, wenn eine Kopie abgehakt hat). (2) Ist die Beschreibung des Gewinners leer und die des Verlierers nicht, gilt die des Verlierers. (3) Unterscheiden sich Titel oder (beide nicht leere) Beschreibung, bekommt das Vorhaben genau eine Notiz: „Zwei Rechner haben dieses Vorhaben gleichzeitig geändert. Nicht übernommener Stand – Titel: „<Titel>“ · Beschreibung: <Beschreibung>“ (nur die abweichenden Teile). Stufe, `isBug`, `isDiscarded`, Nummer weiter vom neueren Stand. Das Ergebnis ist unabhängig von der Reihenfolge der Kopien.
- **Umsetzung:**
  1. `merge(_:_:)` wie im Ziel erweitern. Notiz-id `"merge-" + <Hex>` aus einem selbst implementierten stabilen Hash (FNV-1a über Verlierer-Titel + Verlierer-Beschreibung; `hashValue` ist je Prozess zufällig und scheidet aus); `date` = `updated` des Verlierers, `machine` = "". Notiz nur anhängen, wenn die id noch nicht vorhanden ist.
  2. Gleichstand bei `updated` deterministisch entscheiden (heute `a.updated >= b.updated ? a : b`, nicht kommutativ): zuerst längerer kodierter Inhalt, dann lexikographisch der Titel, dann die Beschreibung.
  3. Kommentare über der Klasse (Z. 3-7) und über `merge` anpassen.
- **Tests & Abnahme:** `PoolAndSyncTests` (beim Konfliktkopien-Test): (1) Reproduktion → Stufe Bauen, Beschreibung von A, beide Kriterien, c1 abgehakt; (2) beide Kopien mit unterschiedlichem Titel und Beschreibung → genau eine Notiz mit obigem Text; `merge(a,b) == merge(b,a)` (auch bei gleichem `updated`); zweimal Laden + Speichern erzeugt keine zweite Notiz; (3) drei Kopien → Ergebnis unabhängig von der Dateireihenfolge.
- **Risiken / Abhängigkeiten:** Der Notiztext erscheint in `rb show`/Inspektor; `reviewBadge` wertet nur Notizen mit festen Präfixen aus und bleibt unberührt.

### RB-10 · Zwei Rechner mit gleichem Namen überschreiben sich beim „Stand sichern“ nicht mehr
- **Priorität:** P1
- **Bereich:** Kern
- **Problem:** Der Rechnername kommt aus dem Hostnamen. Heißen zwei Rechner gleich, sichern beide per `push --force` auf dasselbe `refs/relaybox/<Name>/<Branch>` (`Sources/RelayboxCore/GitSync.swift:160-161`); `sync` überspringt Refs des „eigenen“ Namens (:214). Beleg (zwei Klone, beide `MACHINE="MacBook-Pro"`): A `rb park demo` → Ref f91007b; B `rb park demo` → „✓ demo: Stand gesichert (1 Dateien) → main auf MacBook-Pro“, Ref jetzt 1c0e64e, A's Commit auf dem Remote nicht mehr erreichbar; `rb sync demo` auf beiden: „✓ demo: Aktuell (main).“
- **Ziel:** `park` erkennt, dass auf seinem Ref ein Stand liegt, den diese Arbeitskopie nicht selbst gesichert hat, und sichert dann nicht (ok = false): „<Projekt>: Unter dem Rechnernamen „<Name>“ liegt auf dem Server schon ein gesicherter Stand, den dieser Rechner nicht kennt – heißen zwei Rechner gleich? Bitte einem der beiden einen eigenen Namen geben (MACHINE= in ~/.config/relaybox/config), dann nochmal. Es wurde nichts überschrieben. War es dieser Rechner selbst (Ordner neu geholt)? Dann erst „Stand holen“.“
- **Umsetzung:**
  1. `GitSync.park`: nach jedem erfolgreichen Push die gepushte Commit-ID lokal merken: `git config --local relaybox.parked.<encodeBranch(branch)> <id>` (liegt außerhalb von `refs/relaybox/`, der Fetch überschreibt es nicht).
  2. Vor dem Force-Push (:160): `runGit(["ls-remote", "origin", ref])`, Commit-ID aus der ersten Spalte. Liegt dort eine ID, die weder die gemerkte ist noch Vorfahr von HEAD (`merge-base --is-ancestor <id> HEAD`; schlägt auch fehl, wenn das Objekt unbekannt ist), mit der Meldung abbrechen.
  3. Schlägt `ls-remote` selbst fehl, weiter wie bisher (der Push meldet den Fehler).
  4. Der vor dem Abbruch erzeugte lokale Commit bleibt; die Meldung sagt deshalb „nichts überschrieben“.
- **Tests & Abnahme:** `PoolAndSyncTests` (bei `testParkAndSyncOnlyFastForwardSameBranch`, Z. 173-230): zwei Klone, beide parken mit `machine: "gleich"` → zweiter `ok == false`, Meldung enthält „heißen zwei Rechner gleich“, Ref im Bare-Repo zeigt weiter den ersten Commit. Zweiter Test: B macht zwischen A's und dem eigenen Park ein `sync` → zweiter Park wird trotzdem abgewiesen. Gegenprobe: derselbe Klon parkt zweimal, dazwischen `git commit --amend` → beide ok.
- **Risiken / Abhängigkeiten:** Ein neu geklonter Ordner desselben Rechners wird einmal abgewiesen, wenn der alte Stand nicht Vorfahr von HEAD ist (Zusatzsatz in der Meldung; nach „Stand holen“ und Vorspulen passt es). Ein zusätzlicher Netzaufruf je Park. Keine Rechner-Kopplung. Der Klammerzusatz „(MACHINE= in ~/.config/relaybox/config)“ gilt nur, bis es einen Befehl dafür gibt: RB-122 (`rb rechner <Name>`) und RB-129 (Einstellungen der App) ersetzen ihn.

### RB-11 · „Stand sichern“ committet kein ungelöstes Zusammenführen
- **Priorität:** P1
- **Bereich:** Kern
- **Problem:** `park` (`Sources/RelayboxCore/GitSync.swift:146-153`) führt blind `git add -A` und `git commit` aus. In einem ungelösten Merge markiert das alle Konflikte als gelöst und schließt den Merge ab – mit Konfliktmarkern in den Dateien. Beleg: `git merge seite` → „CONFLICT (content)“, `UU f.txt`; `rb park demo` → „✓ demo: Stand gesichert (1 Dateien) → main auf <Rechner>“; danach Merge-Commit „relaybox: Stand gesichert (…)“ mit 2 Eltern, `f.txt` enthält `<<<<<<< HEAD … >>>>>>> seite`.
- **Ziel:** Gibt es ungelöste Konflikte, sichert `park` nicht (ok = false, nichts gestaged/committet): „<Projekt>: Hier läuft gerade ein Zusammenführen mit ungelösten Konflikten – bitte erst abschließen oder abbrechen, dann nochmal sichern. Es wurde nichts geändert.“ Ein Merge, dessen Konflikte alle gelöst sind, darf gesichert werden.
- **Umsetzung:**
  1. `GitSync.swift`: `static func hasUnmergedPaths(in dir: String) -> Bool` – true, wenn `git ls-files --unmerged` eine nicht leere Ausgabe hat.
  2. In `park` direkt nach der Branch-Prüfung (ca. Z. 145) abfragen und mit der Meldung zurückkehren.
  3. Rebase muss nicht geprüft werden (HEAD ist dann losgelöst, `park` lehnt in Z. 143-145 schon ab); `sync` ist durch die „Offene lokale Änderungen“-Abfrage geschützt.
- **Tests & Abnahme:** `PoolAndSyncTests`: Repo mit zwei divergierenden Branches, `git merge` mit Konflikt → `park` `ok == false`, Meldung enthält „Zusammenführen“, `rev-parse HEAD` unverändert, `status --porcelain` zeigt weiter `UU`. Gegenprobe: normaler schmutziger Stand wird gesichert.
- **Risiken / Abhängigkeiten:** Die App zeigt die Meldung bereits im Bericht „Stand sichern: 1 Projekt nicht gesichert“ (`App/Mac/RelayboxStore.swift:478-481`).

### RB-12 · Projektname, IDs und Anhang-Namen aus dem Pool als Pfadteile prüfen
- **Priorität:** P1
- **Bereich:** Kern
- **Problem:** Werte aus dem geteilten Pool werden ungeprüft zu Pfaden: Projektname (`projects/\(project)/tasks`, `Sources/RelayboxCore/TaskPool.swift:21-34`), `id` aus der JSON-Datei (`\(copy.id).json`, :263; Löschen :310), Feature-ID (:380), Anhang-Name (:389, :399-401) und das Feld `project` **in** der Vorhaben-Datei (`loadItems` übernimmt es, `saveItem` :258-262 baut daraus den Pfad). Belege (Scratch-Pool): projects.conf-Zeile `../../outside/namensflucht⇥-`, `rb -p '../../outside/namensflucht' neu "Titel"` → „✓ V-1 angelegt in ../../outside/namensflucht“, Datei entsteht außerhalb des Pools; Vorhaben mit `"id": "../../../../out/ID-FLUCHT"`, `rb -p demo fertig V-2` → geschrieben wird `out/ID-FLUCHT.json`; Datei mit `"project": "../../outside/pf"`, `rb -p demo fertig V-7` → „✓ V-7 (../../outside/pf) als Fertig markiert“.
- **Ziel:** Zentrale Prüfung im Kern: Ein Pfadteil ist gültig, wenn nicht leer, nicht `.`/`..`, ohne `/`, `\`, NUL und ohne Steuerzeichen (< U+0020, U+007F). Ungültige Einträge aus dem Pool werden beim Lesen übersprungen; Schreiben mit ungültigem Namen wirft: „„<Wert>“ ist kein gültiger Name (keine Schrägstriche, kein „..“).“ `rb projekt add` und die App lehnen solche Ordnernamen mit demselben Satz ab. Das Feld `project` eines geladenen Vorhabens ist immer das Projekt, aus dessen Ordner es geladen wurde.
- **Umsetzung:**
  1. Neue Datei `Sources/RelayboxCore/PoolPath.swift`: `public enum PoolPath { public static func isSafeComponent(_ s: String) -> Bool }`.
  2. `TaskPool.parseProjectsConf` (:59-78): Zeilen mit ungültigem Namen überspringen.
  3. `loadItems(project:)` (:157-170) und `loadFeatures` (:352-364): Einträge mit ungültiger `id` überspringen; `project` beim Laden auf den Ordner-Projektnamen setzen (Eingang: nil); `attachments` auf gültige Namen filtern.
  4. `saveItem` (:258), `saveFeature` (:376), `saveAttachment` (:386), `addProject` (:110): `id`, `project` und Dateinamen prüfen, sonst `PoolError.invalidName(String)` mit dem Zieltext werfen. `attachmentURL` (:399) gibt `URL?` zurück (nil bei ungültigem Namen); einziger Aufrufer `App/Mac/ItemInspectorView.swift:185` nutzt bereits `if let`.
  5. `ProjectArchive.loadArchiveRecords` (:66-77): Einträge mit ungültigem `name` überspringen.
  6. `LegacyPoolImport`: importierte Projekt-/Ordnernamen prüfen, Ungültige in `skipped` zählen.
- **Tests & Abnahme:** `PoolAndSyncTests`: `parseProjectsConf` verwirft `../x⇥-`; Vorhaben mit id `../../raus` wird nicht geliefert; Vorhaben mit fremdem `project` wird unter dem Ordner-Projekt geführt und beim Speichern im Ordner geschrieben; `saveAttachment` mit `../a.png` wirft; `attachmentURL` liefert nil. Abnahme: die drei Reproduktionen finden den Eintrag nicht bzw. schlagen fehl; `find <Scratch>/out <Scratch>/outside -name '*.json'` bleibt leer.
- **Risiken / Abhängigkeiten:** Projekte, deren Name `\` oder Steuerzeichen enthält, verschwänden aus der Liste – praktisch ausgeschlossen (Name = Ordnername). RB-8 ändert ebenfalls `loadItems`; RB-40 und RB-35 bauen darauf auf.

### RB-13 · Fehlender Pool-Ordner wird nicht mehr als leerer Pool behandelt und still angelegt
- **Priorität:** P1
- **Bereich:** CLI
- **Problem:** Zeigt die Konfiguration auf einen Ordner, den es (gerade) nicht gibt (Sync-Dienst nicht eingerichtet, Laufwerk nicht eingebunden), meldet `rb status` nur „! Noch keine Projekte eingerichtet. …“ (Exit 0); `rb neu "x"` → „✓ V-1 angelegt in Eingang: x“ und legt den Ordner selbst an – ein lokaler Schatten-Pool. Code: `RelayboxConfig.load` prüft den Ordner nicht (`Sources/RelayboxCore/Models.swift:285-307`), `CLIContext.load` (`Sources/rb/WorkflowCommands.swift:9-13`), `Sources/rb/RBMain.swift:40`.
- **Ziel:** Jeder Befehl außer `hilfe`, `--version`, `install`, `pool …` bricht ab, wenn der Pool-Ordner kein vorhandener Ordner ist (stderr, Exit 1, nichts wird angelegt):
  `✗ Pool-Ordner nicht gefunden: <Pfad>`
  `• Ist der Sync-Ordner auf diesem Rechner eingerichtet und verbunden? Anderen Ordner wählen: rb pool setzen <Pfad>`
  `rb pool` zeigt hinter dem Pfad zusätzlich „(Ordner fehlt)“ in Gelb. `rb pool setzen <Pfad>` legt den Ordner weiterhin an.
- **Umsetzung:**
  1. `Models.swift`: `public var poolFolderExists: Bool` an `RelayboxConfig` (`fileExists(atPath:isDirectory:)`, muss Ordner sein).
  2. `RBMain.swift`, direkt nach `guard let ctx = CLIContext.load()` (Z. 40-55): bei `!ctx.config.poolFolderExists` die zwei Zeilen (`UI.err`, `UI.info`), `return 1`.
  3. `poolCommand`-Übersicht (Z. 289-290): Zusatz „(Ordner fehlt)“.
- **Tests & Abnahme:** Kern-Test für `poolFolderExists` (vorhanden / fehlt / ist Datei). Abnahme: `RELAYBOX_POOL=<nicht vorhanden> rb status; echo $?` → zwei Zeilen, Exit 1; `rb neu x` → gleiche Meldung, Ordner entsteht nicht; `rb hilfe` und `rb pool` funktionieren.
- **Risiken / Abhängigkeiten:** Bewusste Verhaltensänderung für Skripte, die per `RELAYBOX_POOL` auf einen noch nicht existierenden Ordner zeigen. Die Mac-App ist nicht Teil dieser Karte.

### RB-14 · Cockpit: Eingefügter Text wird nie als Tastenbefehle ausgeführt
- **Priorität:** P1
- **Bereich:** TUI
- **Problem:** Das Cockpit kennt kein Einfügen; jedes eingefügte Zeichen ist ein Tastendruck. Im Formular „Neu anlegen“ springt der erste Zeilenumbruch ins Feld „Story“, der zweite speichert; alle weiteren Zeichen laufen durch den Normalmodus (x = Löschen, y/Enter = bestätigen, f = Fertig, u = Sichern …). Beleg (pty): Vorhaben-Spalte, V-14 gewählt, `n`, `1`, dann in einem Rutsch „Neuer Titel\nErste Zeile der Beschreibung\nxy zweite Zeile\n“ → V-60 angelegt, danach V-14 „Geprüftes Vorhaben“ gelöscht (`isDiscarded=true`), V-11 markiert. Code: `Sources/rb/TUI.swift:364-386`, :214-321, :892-909 (kein Bracketed Paste); `Sources/RelayboxCore/TerminalKeys.swift:24-35`.
- **Ziel:** Eingefügter Text landet nur als Text im aktiven Eingabefeld. In einzeiligen Feldern (Titel, Filter, Befehl, Kriterium) werden Zeilenumbrüche und Tabs zu je einem Leerzeichen; im Feld „Story“ bleiben Zeilenumbrüche erhalten (gespeichert als `\n`, angezeigt als „ ⏎ “). Ist kein Eingabefeld aktiv, wird Eingefügtes verworfen; Statuszeile: „Einfügen geht nur in einem Eingabefeld.“
- **Umsetzung:**
  1. `TerminalKeys.swift`: `TerminalKey` um `case paste(String)`. In `decodeEscape` CSI-Parameter mitsammeln; bei `ESC [ 200 ~` alle folgenden Bytes bis `ESC [ 201 ~` lesen (dafür `next` mit längerem Timeout bzw. zweite Closure `nextBlocking`; Obergrenze 1 MiB, danach abbrechen und das bisher Gelesene liefern), als UTF-8 in `.paste`, `\r\n` und `\r` → `\n`.
  2. `TUI.swift`, `enterTUI()` (:907): zusätzlich `ESC[?2004h`; `leaveTUI()` (:913) und `TerminalGuard.restoreBytes` (:17): `ESC[?2004l`.
  3. `Key` (:871-889) um `.paste(String)`.
  4. `handleOverlay` (`.createForm`/`.editForm` :364, `.addCriterion` :408) und `handleInput` (`.filter`/`.command` :480): `.paste(text)` an das aktive Feld anhängen (einzeilig: Steuerzeichen → Leerzeichen; Story: `\n` behalten); Filter über `changeFilter`.
  5. Hauptschleife (:214) und übrige Overlays: `.paste` → Statusmeldung.
  6. Für Terminals ohne Bracketed Paste: in `readKey()` (:921) nach einem Enter in einem Formular prüfen, ob sofort (poll 0 ms) weitere Bytes anliegen; wenn ja, diese bis zur Leere als Paste behandeln.
- **Tests & Abnahme:** `Tests/RelayboxCoreTests/TerminalKeyTests.swift`: (a) `ESC[200~Titel\nx y\nESC[201~` → genau ein `.paste("Titel\nx y\n")`; (b) Paste ohne Endmarker → `.paste` mit dem Gelesenen, keine Einzeltasten; (c) `ESC[3~` bleibt nil. pty-Abnahme: obige Folge erneut → V-14 bleibt, nichts markiert/gelöscht, der Text steht in Titel bzw. Story.
- **Risiken / Abhängigkeiten:** Berührt den Tasten-Decoder im Kern (auch Linux). tmux/screen reichen Bracketed Paste nur weiter, wenn das äußere Terminal es kann – deshalb Schritt 6. RB-70 ändert dieselben Formular-Zweige.

### RB-15 · Cockpit: Löschen nur mit `x`, Bestätigen nur mit `j`/`y`
- **Priorität:** P1
- **Bereich:** TUI
- **Problem:** Im Normalmodus löst auch die Rücktaste „Löschen“ aus (`Sources/rb/TUI.swift:267`, Detailansicht :404), und in der Abfrage bestätigt Enter (:425), obwohl die Fußzeile nur „[j] Löschen · [n/Esc] Abbrechen“ nennt. Beleg (pty): `Tab / kriter Enter j Backspace Enter` hat V-10 gelöscht. Die Abfrage nennt nur die Anzahl („1 Vorhaben wirklich löschen?“, :844-847); im Cockpit gibt es kein Zurückholen.
- **Ziel:** Löschen wird nur mit `x` ausgelöst; Rücktaste tut im Normalmodus und in der Detailansicht nichts. Die Abfrage bestätigt nur `j` oder `y`; Enter, Esc, n, q und jede andere Taste brechen ab. Dialog:
  ```
  ╭ Löschen bestätigen ──────────────────────────╮
  │ V-10 Lange Beschreibung und viele Kriterien  │
  │ wirklich löschen?                            │
  ╰─ [j] Löschen · [Enter/Esc] Abbrechen ────────╯
  ```
  Bei mehreren: erste Zeile „3 Vorhaben: V-1, V-3, B-2“ (nach der sechsten Kennung „ …“). Statuszeile danach: „V-10 gelöscht.“ bzw. „3 Vorhaben gelöscht.“; bei Abbruch „Nichts gelöscht.“
- **Umsetzung:**
  1. `TUI.swift` :267 und :404: `.backspace` aus den case-Listen entfernen.
  2. `handleOverlay` `.confirmDelete` (:423-433): `.enter` in den Abbrechen-Zweig; `default:` bricht ebenfalls ab; `statusMessage = "Nichts gelöscht."`.
  3. `renderOverlay` `.confirmDelete` (:844-847): Zeilen aus `pendingDelete` bauen (Kennung `tag`, Titel mit `padPlain` gekürzt), Fußzeile wie oben.
  4. Erfolgsmeldung (:429) wie im Ziel.
- **Tests & Abnahme:** pty-Abnahme: (a) `Tab j Backspace` → kein Overlay; (b) `Tab j x Enter` → Vorhaben bleibt, „Nichts gelöscht.“; (c) `Tab j x j` → gelöscht, „V-… gelöscht.“; (d) Dialog zeigt Kennung und Titel.
- **Risiken / Abhängigkeiten:** Enter bestätigt nicht mehr – gewollt (zerstörende Aktion ohne Rückweg). RB-63 überführt die Meldungen in die neue Statusfunktion.

### RB-16 · Cockpit: Vorhaben-Tasten wirken nur bei aktiver Vorhaben-Spalte
- **Priorität:** P1
- **Bereich:** TUI
- **Problem:** Ist die Projektspalte aktiv, ist rechts keine Zeile hervorgehoben (`Sources/rb/TUI.swift:733`), die Vorschau zeigt aber das zuletzt gewählte Vorhaben (:720-729), und `f` setzt genau dieses ohne Rückfrage auf Fertig (:272-282, keine Spaltenprüfung). Beleg (pty): `Tab j j Tab`, dann `f` → „1 Vorhaben als Fertig markiert.“, V-1 liegt unter „▸ FERTIG (1)“. `o`/`i` (:261-263), `a`, `p`, `d` (:292-315) nutzen dasselbe gemerkte Vorhaben; Enter (:472) und `x` (:268) sind dagegen auf die Vorhaben-Spalte begrenzt. Im Cockpit lässt sich „Fertig“ nicht zurücknehmen.
- **Ziel:** Ein Vorhaben gilt nur als gewählt, wenn die Vorhaben-Spalte aktiv ist. In der Projektspalte: Vorschau zeigt „  [Tab] wechselt zu den Vorhaben dieses Projekts.“; `f`, `o`/`i`, `x` und Leertaste auf einer Projektzeile setzen nur die Statuszeile „Erst mit [Tab] ein Vorhaben auswählen.“ (Leertaste auf einer Kategoriezeile klappt weiter auf/zu); `a` und `d` fragen wie heute ohne Auswahl nach der „Vorhaben-Nr“; `p` prüft ohne Vorhaben-Bezug. `f` wirkt in der Projektspalte auch nicht auf mit Leertaste markierte Vorhaben. Die alte Meldung „Erst ein Vorhaben rechts markieren.“ entfällt. Leertext der Vorschau in der Vorhaben-Spalte ohne Auswahl: „  Mit ↑/↓ ein Vorhaben auswählen.“
- **Umsetzung:**
  1. `TUI.swift`: `private var focusedItem: WorkItem? { activePane == .items ? selectedItem : nil }`.
  2. In der Hauptschleife `selectedItem` durch `focusedItem` ersetzen bei o/i (:262), a (:295), p (:302), d (:312); in `bulkOrCurrent()` (:640-643) `focusedItem` verwenden und markierte Vorhaben nur bei `activePane == .items` liefern.
  3. `f` (:272-282), `x` (:267-271) und Leertaste auf einer Projektzeile (:241-251): bei `activePane == .projects` die Statusmeldung setzen.
  4. :263 Text ersetzen.
  5. Vorschau (:720-729): Titelzeile und Inhalt über `focusedItem`, Leertexte je Spalte wie im Ziel (ersetzt „Markiere ein Vorhaben für Details & Kriterien.“).
  6. `handleOverlay` `.itemDetail` (:388) nutzt weiter `selectedItem` (nur aus der Vorhaben-Spalte erreichbar).
- **Tests & Abnahme:** pty-Abnahme: `Tab j j Tab f` → Stufen unverändert („▾ IDEEN (2)“), Statuszeile mit dem Text; `Tab j f` setzt weiter auf Fertig; Vorschau in der Projektspalte zeigt den Hinweis.
- **Risiken / Abhängigkeiten:** `p`/`a` aus der Projektspalte beziehen sich nicht mehr auf das zuletzt gewählte Vorhaben (gewollt). RB-75 und RB-79 nutzen `focusedItem`; Texte dieser Karte sind maßgeblich.

### RB-17 · Mac-App: Offener Inspektor sprengt das Fenster-Layout nicht mehr
- **Priorität:** P1
- **Bereich:** Mac-App
- **Problem:** Ist ein Vorhaben geöffnet (Inspektor fest 340 pt, `App/Mac/ContentView.swift:78-88`), passt der Inhalt nicht ins Fenster; SwiftUI zentriert und schneidet beidseitig ab. Bei 1100×700 (Standardgröße) verschwindet der Projektname, der Branch-Chip ist eine leere Pille, die Seitenleiste ist angeschnitten; bei 880 (Mindestbreite, `App/Mac/RelayboxApp.swift:14`) liegen Schließen-Knopf und Papierkorb des Inspektors außerhalb des Fensters. Ursache: drei Menüs mit `.fixedSize()` in der Kopfzeile (`App/Mac/BoardView.swift:101-158`) plus Mindestbreite der Spalten. Bilder: `$BELEGE/gui-ux/insp-880.png`, `$BELEGE/gui-ux/insp-1100.png`, `$BELEGE/gui-ux/insp-1280.png` (erst hier in Ordnung).
- **Ziel:** Bei jeder erlaubten Fenstergröße bleiben mit offenem Inspektor sichtbar: ganze Seitenleiste, Projektname (notfalls mit „…“), Branch-Chip mit Text, Schließen-Knopf und Papierkorb. Regeln: (1) Die Kopfzeile schaltet bei Platzmangel auf Symbol-Knöpfe um (gleiche Menüs, Tooltips „KI starten“, „Aktionen“, „Neu“). (2) Mit geöffnetem Vorhaben beträgt die Mindestbreite 1040 statt 880; ein schmaleres Fenster wächst beim Öffnen. (3) Die Filterleiste mit aktiver Markierung („n markiert“, „Fertig“, „Löschen“, „Auswahl aufheben“) bricht bei Platzmangel in eine zweite Zeile um.
- **Umsetzung:**
  1. `BoardView.swift`, Kopfzeile: die **ganze** Kopfzeile in `ViewThatFits(in: .horizontal) { header(compact: false); header(compact: true) }` legen; kompakt: `.labelStyle(.iconOnly)` + `.help(...)` + `.accessibilityLabel(...)` mit den drei Texten. Knopfgruppe in eine private Funktion `actionButtons(compact:)` auslagern.
  2. Projektname (Z. 59): `.layoutPriority(1).frame(minWidth: 70, alignment: .leading).truncationMode(.tail)`; Branch-Chip `.fixedSize()`.
  3. Filterleiste (Z. 180-194): `ViewThatFits(in: .horizontal)` mit einer einzeiligen und einer zweizeiligen Variante (Markier-Aktionen in der zweiten Zeile).
  4. `ContentView.swift`: am Wurzel-View `.frame(minWidth: store.inspectedItem == nil ? 880 : 1040, minHeight: 560)` (statt in der Scene); BoardView/InboxView `.frame(minWidth: 420)`.
  5. Wächst das Fenster nicht von selbst (im echten Fenster prüfen): `.onChange(of: store.inspectedItemID)` → `NSApp.keyWindow?.setFrame` auf mindestens 1040 Breite.
- **Tests & Abnahme:** Kein App-Testziel; Fensterbilder: geöffnetes Vorhaben bei angeforderten 880 (Fenster wird 1040) und bei 1100×700 – Seitenleiste vollständig, Name lesbar, Chip mit „main“, xmark und Papierkorb sichtbar; zusätzlich „Inspektor offen + Karte markiert bei 1040“; ohne Inspektor bei 880 Name nicht kürzer als in `$BELEGE/gui-ux/voll-880.png`. `xcodegen generate` + `xcodebuild … build` grün.
- **Risiken / Abhängigkeiten:** Berührt Kopfzeile und Filterleiste wie RB-87, RB-99, RB-84 – der Reihe nach umsetzen.

### RB-116 · `rb pruefen` erkennt, wenn die Prüf-KI in einem anderen Ordner gearbeitet hat
- **Priorität:** P1
- **Bereich:** CLI
- **Problem:** `rb pruefen` startet die Prüf-KI nicht-interaktiv im Projektordner (`AIRunner.runPrompt` → `Shell.run(…, cwd:)`, `Sources/RelayboxCore/AIRunner.swift:83-93`) und wertet nur die Zeile `ERGEBNIS:` aus (`Sources/rb/WorkflowCommands.swift:507-512`). Antigravity (`agy` 1.5.31) arbeitet im Druckmodus aber nur dann im aktuellen Ordner, wenn dieser Ordner dort schon freigegeben ist; sonst nimmt es **stillschweigend einen anderen, früher freigegebenen Projektordner** – ohne Rückfrage, Exit 0. Belege (Wegwerf-Repo, das `agy` noch nie gesehen hat; `$BELEGE/luecken/g4`): `agy -p "… Antworte nur mit dem absoluten Pfad des Ordners, den du als Arbeitsordner verwendest"` → Pfad eines ganz anderen Projekts; `agy -p "Lege im aktuellen Ordner eine Datei geschrieben.txt … an"` → „Die Datei … wurde mit dem Inhalt `x` angelegt.“ – die Datei lag danach **in jenem anderen Projekt**, nicht im Wegwerf-Repo. Gegenprobe aus einem bei `agy` freigegebenen Ordner: derselbe Aufruf nennt den aktuellen Ordner. Interaktiv (`agy -i …`) fragt `agy` im neuen Ordner „Do you trust the contents of this project? › Yes, I trust this folder / No, exit“ – im Druckmodus entfällt die Frage. `claude -p` nennt den aktuellen Ordner. Folge: Die Prüfung von Projekt A kann über Projekt B urteilen (und dort Dateien ändern); das Urteil landet als `[pruefung:ok:agy]` am Vorhaben von A.
- **Ziel:** Die Prüf-KI muss ihren Arbeitsordner nennen; `rb pruefen` vergleicht ihn mit dem Projektordner und verwirft das Urteil, wenn er nicht passt. Am Vorhaben wird dann nichts geändert, Exit 1, Meldungen auf stderr:
  - anderer Ordner: „Prüfung nicht durchgeführt: <KI-Name> hat nicht in diesem Projekt gearbeitet, sondern in <genannter Pfad>. <Tag> bleibt unverändert.“ (ohne Vorhaben entfällt der letzte Satz) und als zweite Zeile (`UI.info`): „<KI-Name> kennt diesen Ordner noch nicht: einmal `rb <kürzel>` in diesem Projekt starten, den Ordner dort freigeben, die Sitzung beenden – dann nochmal prüfen.“
  - Zeile fehlt: „Prüfung ohne Ergebnis: <KI-Name> hat seinen Arbeitsordner nicht genannt (Zeile „ORDNER: …“ fehlt). <Tag> bleibt unverändert.“
- **Umsetzung:**
  1. `Sources/rb/WorkflowCommands.swift`, `reviewAndMerge`, Prompt: den Schluss ersetzen durch
     ```text
     Antworte am Ende mit genau diesen zwei Zeilen:
     ORDNER: <absoluter Pfad des Ordners, in dem du gearbeitet hast>
     ERGEBNIS: OK <kurze Zusammenfassung>
     (oder statt der zweiten Zeile: ERGEBNIS: ZURUECK <konkreter Grund>)
     ```
  2. `Sources/RelayboxCore/DriveRules.swift`, `ReviewVerdict`: neues Feld `public var workFolder: String?` – der Rest der **letzten** Zeile, die (nach Entfernen von `*`, Backticks und Leerzeichen am Anfang) mit `ORDNER:` beginnt; umschließende Backticks/Anführungszeichen entfernen.
  3. Ebenda reine Funktion `public static func sameFolder(_ reported: String, _ expected: String) -> Bool`: beide Pfade über `URL(fileURLWithPath:).resolvingSymlinksInPath().standardizedFileURL.path` normalisieren (so sind `/tmp/x` und `/private/tmp/x` gleich), abschließenden `/` entfernen, ohne Beachtung der Groß-/Kleinschreibung vergleichen; `~/…` vorher über `RelayboxConfig.expandTilde` auflösen.
  4. `reviewAndMerge`: nach dem Lauf, **vor** dem Auswerten des Urteils: `guard let folder = verdict.workFolder` (sonst Meldung „ohne Ergebnis“, `return 1`), dann `guard ReviewVerdict.sameFolder(folder, cwd)` (sonst Meldung „nicht durchgeführt“ + Hinweiszeile, `return 1`). In beiden Fällen kein `pool.update`.
  5. `README.md`, bei `rb pruefen` einen Satz ergänzen: „Die Prüf-KI muss den Ordner nennen, in dem sie gearbeitet hat; passt er nicht zum Projekt, zählt die Prüfung nicht.“
- **Tests & Abnahme:** `PoolAndSyncTests` (Prüf-Urteil): `parse("ORDNER: /a/b\nERGEBNIS: OK passt").workFolder == "/a/b"`; mit Backticks und `**ORDNER:**`; ohne Zeile → nil; zwei ORDNER-Zeilen → die letzte. `sameFolder("/tmp/x/", "/private/tmp/x")` wahr (nur macOS, unter Linux überspringen), `sameFolder("/a/B", "/a/b")` wahr, `sameFolder("/a/c", "/a/b")` falsch. Abnahme mit Attrappen-`codex`: (a) gibt „ORDNER: /irgendwo/anders“ + „ERGEBNIS: OK x“ aus → `rb pruefen V-1 --entwickelt-mit claude --mit codex` → Meldung „nicht in diesem Projekt gearbeitet“, Exit 1, Vorhaben-JSON byte-gleich; (b) ohne ORDNER-Zeile → „ohne Ergebnis“, Exit 1; (c) mit dem richtigen Pfad → wie bisher bestanden.
- **Risiken / Abhängigkeiten:** Der Ordner ist eine Selbstauskunft der KI – im belegten Fehlerfall nennt sie aber gerade den falschen Ordner. Eine KI, die die Zeile weglässt, wird strenger behandelt als heute (gewollt, P1). Nach RB-1 umsetzen (gleiche Funktion, „nicht gelaufen“ gibt es dort schon); RB-20 und RB-54 ändern dieselbe Stelle. Attrappen in anderen Abnahmen (RB-1, RB-4, RB-18 …) müssen danach die ORDNER-Zeile mit ausgeben. Die Mac-App startet `rb pruefen` im Terminal und ist nicht betroffen.

---

## Stapel 2 – Kern- & CLI-Robustheit

### RB-18 · Kreuz-Prüfung berücksichtigt alle Bau-KIs seit der letzten bestandenen Prüfung
- **Priorität:** P2
- **Bereich:** Kern
- **Problem:** `WorkItem.lastDeveloperDrive` (`Sources/RelayboxCore/Models.swift:119-128`) liefert nur die jüngste `[entwickelt-mit:…]`-Notiz; `reviewAndMerge` (`Sources/rb/WorkflowCommands.swift:477-489`) wählt den Prüfer nur danach. Beleg (Attrappen-CLIs): `rb codex V-1` (Antwort 3), `rb claude V-1` (Antwort 3), `rb pruefen V-1` → „Zweit-KI-Prüfung · ChatGPT (Codex)  ·  wetterstation · entwickelt mit claude“ und „✓ V-1: Zweitprüfung bestanden (codex).“ – Codex prüft Code, den er mitgeschrieben hat. Das verletzt „Kreuz-Prüfung nie durch dieselbe Anbieter-Familie“.
- **Ziel:** Maßgeblich sind alle Bau-KIs seit der letzten bestandenen Prüfung (Notizen `[entwickelt-mit:…]` nach der jüngsten Notiz mit Präfix `[pruefung:ok:`, sonst alle). Der Prüfer darf mit keiner davon eine Familie teilen. Kopfzeile: „… · entwickelt mit codex, claude“. Gibt es keinen zulässigen Prüfer (Exit 2, nichts geschrieben): „Für <Tag> gibt es keinen zulässigen Prüfer: daran haben <Namen, kommagetrennt> gebaut. Kreuz-Prüfung braucht einen anderen Hersteller. Wenn nur der letzte Stand zählt: rb pruefen <Tag> --entwickelt-mit <ki>“. `--entwickelt-mit <ki>` ersetzt die Liste wie bisher durch genau diese KI.
- **Umsetzung:**
  1. `Models.swift`: `public var developerDrives: [DriveKind]` (Reihenfolge des Auftretens, ohne Doppelte, nur Notizen mit `hasPrefix("[entwickelt-mit:")` nach der letzten `[pruefung:ok:`-Notiz); `lastDeveloperDrive` = `developerDrives.last`.
  2. `DriveRules.swift`: Überladungen `canReview(reviewer:developedWith: [DriveKind])` (Familien disjunkt zur Vereinigung), `allowedReviewDrives(developedWith: [DriveKind])`, `defaultReviewer(forDevelopedWith: [DriveKind], configured:) -> DriveKind?` (liefert wirklich nil, wenn keiner passt – kein Rückfall `?? .codex`), `CLIDriveConfig.effectiveReview(developedWith: [DriveKind]) -> DriveKind?`.
  3. `reviewAndMerge`: `devDrives = developedWithOverride.map { [$0] } ?? (targetItem.developerDrives nicht leer ? diese : [org.cli.develop])`; Prüferwahl, Kopfzeile und Fehlermeldungen darauf umstellen.
  4. Die App braucht keine Änderung (`SettingsView.swift:39` nutzt `effectiveReview` mit der eingestellten Bau-KI; Prüfen läuft über `rb`).
- **Tests & Abnahme:** `RelayboxCoreTests`: Notizen codex→claude ⇒ `developerDrives == [.codex, .claude]`, `canReview(.codex, …) == false`, `defaultReviewer == .agy`; claude+codex+agy ⇒ nil; nach `[pruefung:ok:agy]` und neuer claude-Notiz ⇒ `[.claude]`. Abnahme: obige Befehlsfolge wählt „Antigravity (Gemini)“.
- **Risiken / Abhängigkeiten:** Gleiche Grenze („seit letzter bestandener Prüfung“) wie RB-3. RB-19 baut auf den Listen-Funktionen auf.

### RB-19 · Copilot prüft nie; für mit Copilot Gebautes muss der Hersteller genannt werden
- **Priorität:** P2
- **Bereich:** Kern
- **Problem:** `README.md:12` sagt: „GitHub Copilot läuft mit Claude- oder GPT-Modellen und zählt deshalb zu beiden Herstellern: … mit Copilot Gebautes prüft nur Gemini/Antigravity.“ Die Regel steht so in `Sources/RelayboxCore/DriveRules.swift` (ab Z. 74) und `Tests/RelayboxCoreTests/RelayboxCoreTests.swift:15-28`. Laut GitHub (Changelog vom 02.06.2026, https://github.blog/changelog/2026-06-02-gemini-models-in-copilot-cli-cloud-agent-and-the-copilot-app/, und https://docs.github.com/en/copilot/reference/ai-models/supported-models, Abruf 15.12.2026) sind in der Copilot-CLI auch Gemini-Modelle und Modelle weiterer Anbieter wählbar. Relaybox sieht das gewählte Modell nie; prüft `agy` Arbeit, die Copilot mit einem Gemini-Modell gebaut hat, ist die feste Regel verletzt. (Im echten Lauf nicht nachgestellt; die Regel unten ist unabhängig davon richtig, weil das Modell unbekannt ist.)
- **Ziel:** (1) Copilot ist nie Prüfer: `rb pruefen --mit copilot` und `rb antriebe setzen pruefen copilot` → „GitHub Copilot kann nicht prüfen: Die Copilot-CLI kann mit Modellen mehrerer Hersteller laufen, und Relaybox sieht nicht, mit welchem. Erlaubt: claude, codex, agy (anderer Hersteller als gebaut).“ (Exit 2). (2) Steht Copilot unter den Bau-KIs eines Vorhabens (oder ist ohne Vorhaben die eingestellte Bau-KI Copilot) und fehlt `--entwickelt-mit`: „<Tag> wurde mit GitHub Copilot gebaut. Copilot kann mit Modellen mehrerer Hersteller laufen – bitte angeben, welcher Hersteller gebaut hat: rb pruefen <Tag> --entwickelt-mit claude|codex|agy“ (Exit 2, nichts geschrieben; ohne Vorhaben: „Die letzten Änderungen wurden …“). `--entwickelt-mit copilot` liefert dieselbe Meldung. (3) README und AGENTS.md beschreiben das.
- **Umsetzung:**
  1. `DriveRules.swift`: `canReview(reviewer: .copilot, …)` ist immer false; `allowedReviewDrives(...)` enthält nie `.copilot`; `defaultReviewer` überspringt `.copilot`. `CLIDriveConfig`-Initialisierer ersetzt `review == .copilot` durch den Standard-Prüfer.
  2. `Sources/rb/WorkflowCommands.swift`, `reviewAndMerge`: vor der Prüferwahl die Fälle (1) und (2) abfangen (Liste der Bau-KIs aus RB-18; ohne RB-18: `lastDeveloperDrive ?? org.cli.develop`).
  3. `drivesCommand`, Rolle `pruefen`: `copilot` mit Meldung (1) ablehnen.
  4. `App/Mac/SettingsView.swift` (Picker „Zweit-KI-Prüfung (anderer Hersteller)“, Z. 38 ff.): bietet nur `allowedReviewDrives` an (Copilot entfällt dadurch); ist die Bau-KI Copilot, darunter `Text("Copilot kann mit Modellen mehrerer Hersteller laufen – beim Prüfen fragt Relaybox nach dem Hersteller.").font(.caption).foregroundStyle(.secondary)`.
  5. `README.md:12` ersetzen durch: „GitHub Copilot kann je nach Einstellung mit Modellen mehrerer Hersteller laufen (u. a. Anthropic, OpenAI, Google). Relaybox kann das gewählte Modell nicht sehen und behandelt Copilot deshalb vorsichtig: Copilot prüft nie fremde Arbeit, und für mit Copilot Gebautes verlangt `rb pruefen` die Angabe, mit welchem Hersteller gebaut wurde (`--entwickelt-mit claude|codex|agy`), bevor es einen Prüfer eines anderen Herstellers zulässt.“ In `AGENTS.md` beim Punkt „Kreuz-Prüfung“ denselben Inhalt in einem Satz ergänzen.
- **Tests & Abnahme:** `RelayboxCoreTests.swift:15-28` anpassen: Copilot steht in keiner Prüferliste; `CLIDriveConfig(develop: .claude, review: .copilot).review != .copilot`. Abnahme (Attrappen): `rb pruefen V-1` nach `rb copilot V-1` → Meldung (2), JSON unverändert; mit `--entwickelt-mit agy` wird `codex` oder `claude` Prüfer, nie `agy`.
- **Risiken / Abhängigkeiten:** Verschärft eine Produktregel-Aussage (nie dieselbe Familie bleibt gewahrt). Nach RB-18 umsetzen. Die Angabe des Herstellers beruht auf der Auskunft des Nutzers.

### RB-20 · Prüf-Urteil: „OKAY …“ gilt nicht mehr als bestanden
- **Priorität:** P3
- **Bereich:** Kern
- **Problem:** `ReviewVerdict.parse` (`Sources/RelayboxCore/DriveRules.swift:143-148`) prüft `upper.hasPrefix("OK")` ohne Wortgrenze. Beleg: Attrappen-Prüfer gibt „ERGEBNIS: OKAY ist das nicht, Tests rot“ aus → „✓ V-3: Zweitprüfung bestanden (codex).“; die Zusammenfassung wird zu „AY ist das nicht, Tests rot“.
- **Ziel:** Das Urteilswort muss für sich stehen: nach `OK`, `ZURUECK` oder `ZURÜCK` folgt das Zeilenende oder ein Zeichen, das weder Buchstabe noch Ziffer ist. Alles andere ist kein Urteil (mit RB-1: „ohne Ergebnis“; ohne jene Karte: nicht bestanden).
- **Umsetzung:**
  1. `parse`: nach `upper.hasPrefix(word)` das Folgezeichen prüfen: `upper.dropFirst(word.count).first.map { !$0.isLetter && !$0.isNumber } ?? true` (je Wort mit dessen eigener Länge – „ZURÜCK“ und „ZURUECK“ sind verschieden lang).
  2. Zusammenfassung wie bisher aus dem Rest bilden.
- **Tests & Abnahme:** `PoolAndSyncTests` (Prüf-Urteil): „ERGEBNIS: OKAY …“ → nicht bestanden; „ERGEBNIS: OK“, „ERGEBNIS: OK.“, „ERGEBNIS: OK – passt“, „ERGEBNIS: OK: passt“, „**ERGEBNIS:** OK passt“ → bestanden; „ERGEBNIS: ZURUECK, weil …“ → zurückgegeben.
- **Risiken / Abhängigkeiten:** Strenger nur in Fällen, die der Prüf-Prompt ohnehin nicht erlaubt. Nach RB-1 umsetzen (gleiche Funktion).

### RB-21 · Bau-KI ändern stellt einen unzulässig gewordenen Prüfer sichtbar um
- **Priorität:** P2
- **Bereich:** Kern
- **Problem:** Beim Setzen der Bau-KI wird der gespeicherte Prüfer nicht abgeglichen (`Sources/rb/WorkflowCommands.swift`, `drivesCommand`). Beleg: `rb antriebe setzen bauen codex` → nur „✓ Antriebe gespeichert.“; `organize.json` enthält danach `"develop": "codex"`, `"review": "codex"`; angezeigt und verwendet wird über `effectiveReview` (`DriveRules.swift:83-89, 124-126`) „Antigravity (Gemini)“ – ohne Hinweis und unabhängig davon, ob `agy` installiert ist. In der App (Picker „Standard-Antrieb (Entwickeln)“) dasselbe.
- **Ziel:** Wird die Bau-KI geändert und der gespeicherte Prüfer wäre nicht mehr zulässig, wird er im selben Schritt auf einen zulässigen umgestellt (installierte bevorzugt), gespeichert und gemeldet: „! Zweit-KI-Prüfung auf <KI-Name> umgestellt – <alter Name> darf Arbeit von <Bau-KI-Name> nicht prüfen.“; ist die neue Prüf-KI nicht installiert, zusätzlich: „! <KI-Name> ist auf diesem Rechner nicht installiert.“ In der App erscheint derselbe erste Satz als Toast.
- **Umsetzung:**
  1. `DriveRules.swift`: `public func settingDevelop(_ kind: DriveKind, installed: [DriveKind]) -> (config: CLIDriveConfig, changedReviewer: DriveKind?)` an `CLIDriveConfig` – ist `review` für `kind` unzulässig: erste KI aus `DriveRules.allowedReviewDrives(developedWith: kind)`, die in `installed` steht, sonst die erste erlaubte (feste Reihenfolge). `installed` wird übergeben (kein `AIRunner`-Aufruf im Kern-Typ; `installedDrives()` ist `#if !os(iOS)`).
  2. `drivesCommand`, Zweig `bauen`/`develop`: `settingDevelop(kind, installed: AIRunner.installedDrives())` nutzen, speichern, nach „✓ Antriebe gespeichert.“ die `!`-Zeilen mit `UI.warn` ausgeben.
  3. `App/Mac/RelayboxStore.swift`/`SettingsView.swift` (Picker „Standard-Antrieb (Entwickeln)“, Z. 23-25): dieselbe Kern-Funktion aufrufen; bei `changedReviewer != nil` `showToast` mit dem ersten Satz.
- **Tests & Abnahme:** `RelayboxCoreTests`: `CLIDriveConfig(develop: .claude, review: .codex).settingDevelop(.codex, installed: [.claude, .codex])` → review `.claude`, `changedReviewer == .claude`; mit `installed: [.agy]` → `.agy`; mit `installed: []` → `.agy` (feste Reihenfolge); ohne Regelverstoß → unverändert, nil. Abnahme: Befehl oben zeigt die `!`-Zeile, `organize.json` enthält den neuen Prüfer.
- **Risiken / Abhängigkeiten:** Nutzt `updateOrganization` aus RB-7, falls schon umgesetzt. RB-53 ändert die Übersicht/Erfolgsmeldung danach; RB-22 ändert die Picker-Anbindung der App.

### RB-22 · Mac-App schreibt `organize.json` nicht mehr aus dem zwischengespeicherten Stand
- **Priorität:** P2
- **Bereich:** Mac-App
- **Problem:** Kategorie anlegen/zuordnen und jeder Picker in den Einstellungen ändern das im Speicher liegende `store.organization` (Stand des letzten `reloadPool`) und schreiben es komplett zurück (`App/Mac/RelayboxStore.swift:177-209`; `App/Mac/SettingsView.swift:25, 32, 40, 47, 54`: `store.organization.cli.x = $0; store.saveOrganization()`). Neu geladen wird nur bei Start/Aktivieren (:57-62). Hat inzwischen ein anderer Rechner oder `rb antriebe setzen` etwas geändert, überschreibt ein Klick das still. (Code-Lektüre.)
- **Ziel:** Jede Änderung liest `organize.json` unmittelbar vorher frisch und ändert nur das eine Feld. Sichtbares Verhalten und Fehlermeldung bleiben: „Konnte Einstellungen nicht speichern: <Grund> – ist der Pool-Ordner erreichbar?“
- **Umsetzung:**
  1. `RelayboxStore.swift`: `persistOrganization(_:)` ersetzen durch `private func changeOrganization(_ change: (inout Organization) -> Void)` → `try pool.updateOrganization(change)`, im Fehlerfall der bestehende Toast, danach `reloadPool()`.
  2. `addCategory`: Duplikatprüfung in die Closure (gegen den frischen Stand); `assignProject`: Entfernen/Anhängen in der Closure.
  3. `func saveOrganization()` entfernen; neu `func setDrive(_ keyPath: WritableKeyPath<CLIDriveConfig, DriveKind>, _ value: DriveKind)` und `func setAutoMerge(_ on: Bool)` über `changeOrganization`.
  4. `SettingsView.swift:23-55`: die fünf `set:`-Closures darauf umstellen (kein direktes Schreiben in `store.organization`).
- **Tests & Abnahme:** `PoolAndSyncTests`: zwei `TaskPool`-Instanzen auf demselben Ordner; A lädt, B fügt per `updateOrganization` eine Kategorie hinzu, A setzt `updateOrganization { $0.cli.plan = .codex }` → Kategorie von B ist noch da. App-Build grün; `grep -n "pool.saveOrganization" App/Mac` ohne Treffer.
- **Risiken / Abhängigkeiten:** Setzt `updateOrganization` aus RB-7 voraus. Der Bau-KI-Picker nutzt zusätzlich `settingDevelop` aus RB-21.

### RB-23 · Konfliktkopien von `projects.conf` werden zusammengeführt
- **Priorität:** P2
- **Bereich:** Kern
- **Problem:** `projects.conf` wird bei jedem Hinzufügen/Entfernen/Archivieren komplett neu geschrieben (`Sources/RelayboxCore/TaskPool.swift:97-108`); gelesen wird nur der feste Dateiname (:17, :51-54). Ändern zwei Rechner getrennt, legt der Sync-Dienst eine Konfliktkopie an (`projects.sync-conflict-….conf`, `projects (conflicted copy …).conf`, `projects 2.conf`); das Projekt aus der Kopie fehlt überall, ohne Hinweis. Für Vorhaben gibt es die Zusammenführung (:157-194), für die Projektliste nicht. (Code-Lektüre.)
- **Ziel:** Beim Lesen werden alle Dateien im Pool-Wurzelordner vereinigt, deren Name mit `projects` beginnt und auf `.conf` endet: Einträge aus `projects.conf` gewinnen, Einträge mit anderem Namen aus Kopien kommen dazu (ein gleichzeitig entferntes Projekt taucht höchstens wieder auf – die ungefährliche Richtung). Beim nächsten erfolgreichen Speichern werden die Kopien gelöscht. `rb sync` meldet einmalig: „Projektliste: Konfliktkopie des Sync-Dienstes zusammengeführt (<n> Projekt(e) wieder da: <Namen>).“; die App zeigt den Satz als Zeile im Toast nach „Stand holen“.
- **Umsetzung:**
  1. `TaskPool.swift`: private `projectsConflictCopies() -> [URL]` (`hasPrefix("projects") && pathExtension == "conf" && lastPathComponent != "projects.conf"`, keine versteckten Dateien).
  2. In `readProjects()` (aus RB-6; sonst in `loadProjects()`) nach der Hauptdatei die Kopien parsen und Einträge anhängen, deren `name` fehlt.
  3. `saveProjects` löscht nach erfolgreichem Schreiben die Kopien (`try? removeItem`).
  4. `@discardableResult public func mergeProjectConflictCopies() throws -> [String]`: Namen, die nur in Kopien standen; speichert, wenn Kopien da sind; sonst `[]`.
  5. `Sources/rb/WorkflowCommands.swift`, `sync` (vor der Schleife, ca. Z. 92) und `App/Mac/RelayboxStore.swift`, `syncProjects`: mit `try?` aufrufen (im Altformat-Pool wirft Speichern `legacyPool` – dann still überspringen) und den Satz ausgeben (`UI.info` bzw. Toast-Zeile).
- **Tests & Abnahme:** `PoolAndSyncTests`: `projects.conf` mit A,B plus `projects.sync-conflict-20260101-120000-ABCDEFG.conf` mit A,C und `projects (conflicted copy).conf` mit D → `loadProjects()` = A,B,C,D; `mergeProjectConflictCopies()` liefert [C,D]; danach nur noch `projects.conf` mit vier Einträgen; zweiter Aufruf `[]`. Altformat-Pool: wirft `legacyPool`, löscht nichts.
- **Risiken / Abhängigkeiten:** Ein auf A entferntes Projekt kann durch die Kopie von B wieder erscheinen (bewusst). Baut auf RB-6 auf, geht aber auch allein.

### RB-24 · `GitSync.sync`/`park` liefern ein strukturiertes Ergebnis (Grund + Fachhinweis)
- **Priorität:** P2
- **Bereich:** Kern
- **Problem:** `sync` und `park` geben ein Tupel aus `ok` und einem fertigen CLI-Satz zurück. Die App zeigt diesen Satz 1:1 (z. B. „… bitte erst mit `rb park` sichern.“, `Sources/RelayboxCore/GitSync.swift:185`) und erkennt den Fall „weicht ab“ nur per `message.contains("weicht ab")` (`App/Mac/RelayboxStore.swift:455`). Für eigene App-Texte und für Fachhinweise (git-Befehle), die nur ins Terminal gehören, fehlt die Struktur.
- **Ziel:** Rein technische Vorarbeit ohne sichtbare Änderung: Beide Funktionen liefern `struct SyncResult { ok, message, issue, techHint, project }`. `message` bleibt wortgleich (CLI und Tests unverändert); `issue` nennt den Grund; `techHint` ist ein optionaler Zusatz nur fürs Terminal.
- **Umsetzung:**
  1. `GitSync.swift`: `public enum SyncIssue: Sendable, Equatable { case none, dirty, diverged, parkDiffers(machine: String), other }` und `public struct SyncResult: Sendable { public var ok: Bool; public var message: String; public var issue: SyncIssue; public var techHint: String?; public var project: String }`.
  2. `sync`: `issue = .dirty` beim Abbruch wegen offener Änderungen (:185), `.diverged` beim nicht vorspulbaren Upstream (:204), `.parkDiffers(machine:)` beim Hinweis „weicht ab“ (:222 – auch wenn gleichzeitig ein anderer Stand übernommen wurde), sonst `.none`; alle übrigen Fehler `.other`. `park`: `.other` bei Fehlern.
  3. Aufrufer anpassen (Zugriffe `.ok`/`.message` bleiben): `Sources/rb/WorkflowCommands.swift:86-122`, `App/Mac/RelayboxStore.swift:440-481` (dort `contains("weicht ab")` durch `issue` ersetzen), `Sources/RelayboxCore/ProjectArchive.swift:631`, Tests.
  4. `WorkflowCommands.sync`/`park`: ist `techHint` gesetzt, nach der Meldung als eigene `UI.info`-Zeile ausgeben.
- **Tests & Abnahme:** `PoolAndSyncTests`: im „dirty blockiert“-Fall `issue == .dirty`; neuer Test divergierte Branches → `.diverged`; abweichender Park-Stand → `.parkDiffers`. `swift test` und Linux-Lauf grün; Meldungstexte unverändert.
- **Risiken / Abhängigkeiten:** Signaturänderung – alle Aufrufer im selben Commit. Voraussetzung für RB-26 und RB-85; RB-25 hängt Hinweise an `message`.

### RB-25 · `rb sync` weist auf gesicherte Arbeit anderer Rechner auf einem anderen Branch hin
- **Priorität:** P2
- **Bereich:** Kern
- **Problem:** `GitSync.sync` übernimmt gesicherte Stände nur für den ausgecheckten Branch (gewollt) und überspringt alle anderen wortlos (`Sources/RelayboxCore/GitSync.swift:211-226`, `parsed.branch == branch`, sonst `continue`). Beleg: Rechner 1 parkt `feature/x`; Rechner 2 (frischer Klon auf `main`): `rb sync app` → „✓ app: Aktuell (main).“, obwohl `refs/relaybox/<Rechner1>/feature%2Fx` da ist. Für jemanden, der nicht programmiert, sieht das wie verlorene Arbeit aus.
- **Ziel:** An die Erfolgsmeldung (sowohl „Aktuell (…)“ als auch „Stand von <Rechner> übernommen (…)“) wird je fremdem Rechner/Branch ein Hinweis angehängt, wenn der gesicherte Stand weder in HEAD noch in `refs/remotes/origin/<dessen Branch>` enthalten ist und sein Commit jünger als 14 Tage ist: „✓ app: Aktuell (main) – gesicherte Arbeit von <Rechner> liegt auf Branch feature/x (hier ist main gewählt).“ Mehrere mit „, “ getrennt, höchstens drei, danach „ und <n> weitere“. Nichts wird gewechselt oder zusammengeführt.
- **Umsetzung:**
  1. `sync`: Refs mit `for-each-ref --format='%(refname) %(committerdate:unix)' refs/relaybox/` lesen; Einträge mit `parsed.machine != machine && parsed.branch != branch` sammeln, wenn (a) `merge-base --is-ancestor <ref> HEAD` nicht zutrifft, (b) `refs/remotes/origin/<parsed.branch>` nicht existiert oder der Stand kein Vorfahr davon ist, (c) Commit-Datum jünger als 14 Tage.
  2. Hinweise an beide Rückgabewege (:220 und :226) als weitere Teile der Meldung anhängen.
- **Tests & Abnahme:** `PoolAndSyncTests` (an `testParkAndSyncOnlyFastForwardSameBranch` anlehnen): A parkt `feature/x`, B auf `main` synchronisiert → `message.contains("liegt auf Branch feature/x")`, HEAD von B unverändert; nach Merge von `feature/x` nach `origin/main` kein Hinweis; Stand mit Commit-Datum älter als 14 Tage (per `GIT_COMMITTER_DATE`) → kein Hinweis.
- **Risiken / Abhängigkeiten:** Die 14-Tage-Grenze verhindert Dauerrauschen (gesicherte Stände werden nie gelöscht; nach Squash-Merge + gelöschtem Remote-Branch träfe sonst nie eine Prüfung zu). Der Text enthält nicht „weicht ab“. Regel „sync spult nur denselben Branch vor“ bleibt.

### RB-26 · Hinweis „Stand von <Rechner> weicht ab“ sagt, was zu tun ist
- **Priorität:** P3
- **Bereich:** Kern
- **Problem:** Sichert Rechner A einen Zwischenstand und bringt dieselbe Arbeit danach als anderen Commit auf den Server (amend, reset + neuer Commit, Squash), bleibt A's alter Sicherungs-Ref stehen. Jeder andere Rechner bekommt bei jedem `rb sync` „… – Stand von <Rechner> weicht ab – nicht übernommen.“ (`Sources/RelayboxCore/GitSync.swift:211-226`), in der App jedes Mal als Dialog, ohne Hinweis, wie das verschwindet. Beleg: A `rb park demo`, dann `git reset --soft HEAD~1 && git commit … && git push`; B `rb sync demo` zweimal → beide Male der Hinweis; A's eigenes `rb sync` meldet nichts.
- **Ziel:** Hinweistext: „Stand von <Rechner> weicht ab – nicht übernommen (dort erneut „Stand sichern“, dann passt es wieder)“. Im Terminal zusätzlich als eigene Zeile der Fachhinweis: „ansehen: git log HEAD..refs/relaybox/<Rechner>/<Branch>“ (über `techHint`, nicht in der App). Auf dem Rechner, dem der Ref gehört: Ist der eigene Sicherungs-Ref dieses Branches kein Vorfahr von HEAD, die Arbeitskopie sauber und HEAD vollständig im Upstream, hängt `sync` an: „ – der früher gesicherte Stand dieses Rechners ist überholt; „Stand sichern“ aktualisiert ihn“.
- **Umsetzung:**
  1. `GitSync.swift:222`: Text wie oben; der Teilstring „weicht ab“ bleibt. `techHint` mit dem `git log`-Befehl füllen.
  2. In `sync` nach dem Upstream-Schritt: eigenen Ref `parkRef(machine:branch:)` prüfen – existiert lokal (`rev-parse --verify --quiet`), ist nicht Vorfahr von HEAD, `rev-list --count @{u}..HEAD` ist 0, Arbeitskopie sauber → Zusatz anhängen. Kein Push in `sync`.
- **Tests & Abnahme:** `PoolAndSyncTests`: Szenario oben mit zwei Klonen → Meldung auf B enthält „weicht ab“ und „dort erneut“, `techHint` enthält „git log HEAD..refs/relaybox/a/main“; Meldung auf A enthält „überholt“; nach `park` auf A meldet B „Aktuell (main).“ ohne Zusatz.
- **Risiken / Abhängigkeiten:** Setzt `SyncResult.techHint` aus RB-24 voraus.

### RB-27 · „Stand gesichert“ nur, wenn wirklich gesichert wurde
- **Priorität:** P2
- **Bereich:** Kern
- **Problem:** (a) `gitDirtyCount` gibt bei einem git-Fehler 0 zurück (`Sources/RelayboxCore/GitSync.swift:47-52`); `park` hält die Arbeitskopie dann für sauber und meldet Erfolg, `sync` überspringt seine Schutzabfrage (:184). (b) Das Ergebnis von `git add -A` wird verworfen (:146-153). Belege: zwei neue Dateien, `.git/index` beschädigt → `rb park demo` → „✓ demo: Stand gesichert (aktueller Commit) → main auf <Rechner>“; neue Datei mit `chmod 000` → „! demo: Konnte Stand nicht sichern (On branch main).“
- **Ziel:** (a) Lässt sich der Zustand nicht ermitteln: park „<Projekt>: Der Zustand des Ordners ließ sich nicht prüfen (<Grund>) – nichts gesichert.“; sync „… – nichts geholt.“ (b) Scheitert das Vormerken: „<Projekt>: Konnte Stand nicht sichern – <Grund>. Es wurde nichts gesichert.“ mit `<Grund>` aus `errorReason(add.stderr)` (z. B. „open("geheim.txt"): Permission denied“).
- **Umsetzung:**
  1. `GitSync.swift`: `static func dirtyState(in dir: String) -> Result<Int, String>` (Fehlerfall: `errorReason(r.stderr, exitCode: r.exitCode)`); `gitDirtyCount` bleibt als Hülle für die Anzeige (0 im Fehlerfall). Pathspec-Ausnahme für `.relaybox/backlog.md` aus RB-5 beibehalten.
  2. `park` (:146) und `sync` (:184) nutzen `dirtyState` und kehren im Fehlerfall mit den Texten (a) zurück (ok = false).
  3. `park` (:148): `let add = runGit(["add", "-A", …])`; bei `!add.ok` mit Text (b) zurück, ohne commit.
  4. Commit-Fehlermeldung (:151): `errorReason(commit.stderr)`, wenn stderr nicht leer ist, sonst wie bisher.
- **Tests & Abnahme:** `PoolAndSyncTests`: (1) Repo mit unversionierter Datei, `.git/index` mit Unsinn überschrieben → `park` und `sync` `ok == false`, Meldung enthält „ließ sich nicht prüfen“; (2) nicht lesbare neue Datei (unter root überspringen) → `park` `ok == false`, Meldung enthält den git-Grund, kein neuer Commit.
- **Risiken / Abhängigkeiten:** `ProjectArchive.Inspection.dirtyCount` hat einen eigenen werfenden Weg und bleibt. Nach RB-5 umsetzen.

### RB-28 · `MACHINE=` aus der Konfiguration wird bereinigt, bevor es zum Ref-Namen wird
- **Priorität:** P2
- **Bereich:** Kern
- **Problem:** `defaultMachineName()` bereinigt den Hostnamen (`Sources/RelayboxCore/Models.swift:275-283`), ein Wert aus `~/.config/relaybox/config` wird unverändert übernommen (:305). Belege: `MACHINE="Mac von Anna"` → `rb park demo` → „! demo: Push fehlgeschlagen (fatal: invalid refspec 'HEAD:refs/relaybox/Mac von Anna/main').“ – der Sicherungs-Commit ist da schon lokal erstellt. `MACHINE="buero/mac"` → „✓ demo: Stand gesichert …“, Remote hat `refs/relaybox/buero/mac/main`, `parseParkRef` liefert dafür auf jedem anderen Rechner nil (`GitSync.swift:99-108`) – der Stand wird nie übernommen: „✓ demo: Aktuell (main).“
- **Ziel:** Der Rechnername wird beim Laden bereinigt: erlaubt sind Buchstaben, Ziffern, `-`, `_` und `.`; alles andere wird `-`; führende/abschließende Punkte werden entfernt, `..` wird zu `-`, eine Endung `.lock` zu `-lock`; leer → Standardname aus dem Hostnamen. „Mac von Anna“ → `Mac-von-Anna`, `buero/mac` → `buero-mac`, `mac.mini` bleibt `mac.mini`.
- **Umsetzung:**
  1. `Models.swift`: `public static func sanitizedMachineName(_ raw: String) -> String` an `RelayboxConfig` (trimmen, Regeln oben; leer → ""). `defaultMachineName()` nutzt sie für den Hostnamen (Ergebnis wie bisher, da dort Punkte schon ersetzt werden – das Ersetzen von `.` durch `-` im Standardnamen beibehalten).
  2. `load()` (:305): `map["MACHINE"].map(sanitizedMachineName).flatMap { $0.isEmpty ? nil : $0 } ?? defaultMachineName()`.
  3. `RelayboxConfig.init` bereinigt ebenfalls, damit `save()` den sauberen Wert schreibt.
- **Tests & Abnahme:** `RelayboxCoreTests`: `sanitizedMachineName("Mac von Anna") == "Mac-von-Anna"`, `("buero/mac") == "buero-mac"`, `("  ") == ""`, `("mac_mini-2")` und `("mac.mini")` unverändert, `(".x..y.lock")` enthält weder führenden Punkt, `..` noch Endung `.lock`; `GitSync.parseParkRef(GitSync.parkRef(machine: sanitizedMachineName("buero/mac"), branch: "feature/x"))` liefert (`buero-mac`, `feature/x`).
- **Risiken / Abhängigkeiten:** Namen mit bisher gültigen Zeichen bleiben gleich (deshalb bleibt der Punkt erlaubt); Namen mit Leerzeichen/Schrägstrich hatten nie einen brauchbaren Ref. `RelayboxConfig.load()` ist ohne RB-29 nicht direkt testbar – Test auf der reinen Funktion.

### RB-29 · Konfigurationsdatei für Tests umleitbar (`RELAYBOX_CONFIG`)
- **Priorität:** P2
- **Bereich:** Tests
- **Problem:** `RelayboxConfig.configURL` ist fest `~/.config/relaybox/config` (`Sources/RelayboxCore/Models.swift:322-323`). Alles, was die Konfiguration schreibt (`PoolMigration.setPool`, `movePool`, `RelayboxConfig.save`), ist deshalb nicht testbar, ohne die echte Datei anzufassen: `testPoolMigrationCopiesAndVerifiesFiles` (`Tests/RelayboxCoreTests/RelayboxCoreTests.swift:61-73`) prüft nur zwei Fehlerfälle, der Erfolgspfad ist ungetestet. Auch Abnahmen der CLI (`rb pool setzen …`) brauchen bisher ein umgebogenes Home.
- **Ziel:** Ist die Umgebungsvariable `RELAYBOX_CONFIG` gesetzt (absoluter Pfad zur Datei), liest und schreibt Relaybox die Konfiguration dort; sonst wie bisher. Zusätzlich gibt es `RelayboxConfig.load(from:)` und `save(to:)` mit `configURL` als Vorgabe.
- **Umsetzung:**
  1. `Models.swift`: `static var configURL` liest zuerst `ProcessInfo.processInfo.environment["RELAYBOX_CONFIG"]` (nicht leer, absolut), sonst der bisherige Pfad.
  2. `load()`/`save()` in `load(from url: URL = configURL)` / `save(to url: URL = configURL)` umbauen (Elternordner beim Speichern anlegen).
  3. `README.md` (Abschnitt Umgebungsvariablen, siehe RB-113) und `AGENTS.md` nennen `RELAYBOX_CONFIG` als Schalter für Tests und Skripte.
- **Tests & Abnahme:** `PoolAndSyncTests`: Speichern nach `<temp>/config` mit `projectsDir`, Laden von dort → Werte stimmen; mit `setenv("RELAYBOX_CONFIG", <temp>/config)` zeigt `configURL` dorthin (im tearDown `unsetenv`; `setenv` gilt prozessweit – nur in Tests verwenden, die nicht parallel im selben Prozess laufen). Die echte `~/.config/relaybox/config` bleibt unberührt (mtime vergleichen, falls vorhanden).
- **Risiken / Abhängigkeiten:** Voraussetzung für die Tests in RB-30, RB-31, RB-32, RB-59. RB-33 ändert den Standardpfad; `RELAYBOX_CONFIG` behält Vorrang.

### RB-30 · Pool-Umzug prüft jede Datei und hinterlässt keine halben Kopien
- **Priorität:** P2
- **Bereich:** Kern
- **Problem:** `PoolMigration.movePool` (`Sources/RelayboxCore/PoolMigration.swift:103-157`): (a) Die „Prüfung“ vergleicht nur die Anzahl (`>=`), eine abgeschnittene Kopie besteht. (b) Liegt das Ziel unter `/private/tmp` o. ä. (betrifft Tests/Skripte), meldet der Umzug nach vollständiger Kopie „✗ Prüfung fehlgeschlagen: 0 von 8 Dateien im Ziel angekommen. …“ (Pfad-Normalisierung über `standardizedFileURL`, :105-106). (c) Nach jedem Abbruch bleibt die Teil-Kopie liegen; der zweite Versuch scheitert an „✗ Im Zielordner liegen bereits Dateien: …“. (d) Versteckte Dateien werden wegen `.skipsHiddenFiles` weder kopiert noch gezählt. (e) Der Erfolgspfad ist ungetestet.
- **Ziel:** Der Umzug kopiert zuerst nach `<Ziel>/.relaybox-umzug-<UUID>/`, prüft jede Datei (relativer Pfad vorhanden, gleiche Größe), schiebt erst dann die Einträge der obersten Ebene ins Ziel und räumt bei jedem Fehler den Zwischenordner weg (Ziel bleibt leer, Wiederholen geht). Fehlertext: „Prüfung fehlgeschlagen: <Datei> ist im Ziel nicht vollständig angekommen. Der alte Pool bleibt unverändert, das Ziel wurde wieder geleert.“ Versteckte Dateien werden mitkopiert, nur `.DS_Store` wird ausgelassen.
- **Umsetzung:**
  1. `listRegularFiles`: relative Pfade direkt über `FileManager.subpathsOfDirectory(atPath:)` bzw. `enumerator(atPath:)` holen (liefern relative Namen – keine Pfad-Normalisierung nötig); `.DS_Store` überspringen.
  2. Kopie in den Zwischenordner; Vergleich je Datei über `fileSize`; neuer `MigrationError.verificationFailed(file:)` mit dem Text oben; `defer`/`catch` löscht den Zwischenordner.
  3. Danach oberste Einträge per `moveItem` ins Ziel, Zwischenordner löschen, dann `setPool`.
  4. Die `targetNotEmpty`-Prüfung ignoriert (und löscht) übrig gebliebene `.relaybox-umzug-*`-Ordner.
- **Tests & Abnahme:** `RelayboxCoreTests`: `testPoolMigrationCopiesAndVerifiesFiles` zum Erfolgstest ausbauen (mit `RELAYBOX_CONFIG` aus RB-29): Quelle mit verschachtelten Dateien in `NSTemporaryDirectory()`, Ziel existiert nicht → Report nennt die richtige Anzahl, alle Dateien byte-gleich, Temp-Konfiguration zeigt aufs Ziel. Zweiter Test: Kopierfehler (Ziel-Unterordner schreibgeschützt) → Ziel danach leer, erneuter Aufruf nach Aufheben klappt. Abnahme: `rb pool umziehen /private/tmp/…/neu` (Ziel fehlt) gelingt.
- **Risiken / Abhängigkeiten:** Braucht RB-29 für den Test. RB-31 schreibt seine Markierung nach Schritt 3.

### RB-31 · Nach „Pool umziehen“ erfahren die anderen Rechner davon
- **Priorität:** P2
- **Bereich:** Kern
- **Problem:** `movePool` kopiert den Pool und stellt nur die Konfiguration dieses Rechners um (`Sources/RelayboxCore/PoolMigration.swift:103-141`). Der alte Ordner bleibt vollständig liegen; andere Rechner schreiben dort weiter. Beleg: A `rb pool umziehen …/neu2` → „✓ 9 Dateien kopiert, geprüft und umgestellt“; B `rb -p rezeptbuch neu "…"` → „✓ V-4 angelegt in rezeptbuch“ (im alten Pool); A sieht es nie; `rb status` auf B ohne Warnung. Einziger Hinweis: eine Zeile im Terminal des umziehenden Rechners (`Sources/rb/RBMain.swift:253-262`), in der App keiner (`App/Mac/RelayboxStore.swift:132-141`).
- **Ziel:** Der alte Pool bekommt `UMGEZOGEN.json` (`{"at": <ISO-Datum>, "machine": <Rechner>, "folder": <letzter Ordnername des Ziels>}` – kein absoluter Pfad). Findet Relaybox sie im eingestellten Pool:
  1. `rb status` und der Kopf des Cockpits zeigen: „Dieser Pool ist am <TT.MM.JJJJ> auf <Rechner> umgezogen (neuer Ordner: „<Ordner>“). Bitte hier den neuen Ordner verbinden: rb pool setzen <Pfad>“ (`<Pfad>` steht wörtlich so da).
  2. Die App zeigt an der Stelle des Altformat-Bands: „Dieser Pool ist am <TT.MM.JJJJ> auf <Rechner> umgezogen (neuer Ordner: „<Ordner>“).“ mit Knopf „Neuen Pool-Ordner wählen …“.
  3. Jeder Schreibzugriff wird abgelehnt: „Dieser Pool ist umgezogen (neuer Ordner: „<Ordner>“) – hier wird nichts mehr geändert. Bitte den neuen Ordner verbinden.“ Lesen und `rb pool importieren` bleiben möglich.
  4. `rb pool setzen <markierter Ordner>` fragt: „Dieser Ordner wurde am <TT.MM.JJJJ> als umgezogen markiert. Trotzdem wieder benutzen? [j/N]“ und löscht bei Ja die Markierung (App: Bestätigungsdialog mit demselben Satz, Knöpfe „Abbrechen“/„Wieder benutzen“).
- **Umsetzung:**
  1. `PoolMigration.swift`: `public struct MovedMarker: Codable { at: Date; machine: String; folder: String }`, `public static func movedMarker(in poolPath: String) -> MovedMarker?`, `public static func clearMovedMarker(in:)`; `movePool` schreibt die Datei nach erfolgreichem `setPool` in den alten Ordner (`try?`; `MoveReport.markerWritten: Bool`) und kopiert eine vorhandene `UMGEZOGEN.json` nicht mit.
  2. `TaskPool.swift`: `PoolError.moved(folder:)` mit Text 3; private `refuseIfMoved()` am Anfang von `saveProjects`, `saveOrganization`/`updateOrganization`, `saveItem`, `saveFeature`, `saveAttachment`, `saveArchiveRecord`, `removeArchiveRecord`.
  3. `Sources/rb/WorkflowCommands.swift`, `status` (nach ca. Z. 129) und Cockpit-Kopf: Warnzeile 1 (`UI.warn`).
  4. `Sources/rb/RBMain.swift`, `poolCommand` `setzen`: Rückfrage 4 (Standard Nein, bei EOF Nein); Text nach dem Umzug (:257-258) ergänzen um „Der alte Ordner ist als umgezogen markiert; andere Rechner bekommen dort einen Hinweis.“
  5. `App/Mac/RelayboxStore.swift`, `reloadPool`: Marker in neue Eigenschaft; `App/Mac/ContentView.swift` neben dem Altformat-Band (Z. 45-60) das Band 2, Knopf ruft den vorhandenen Ordner-Dialog; `setPool(path:)` der App mit Bestätigung 4.
  6. `README.md`, Abschnitt zum Pool: ein Satz zur Markierung.
- **Tests & Abnahme:** `PoolAndSyncTests`: Marker von Hand in einen Test-Pool → `movedMarker` liest ihn; `createItem`, `addProject`, `saveOrganization` werfen `PoolError.moved`; `loadItems`, `loadProjects` gehen. Mit RB-29: nach `movePool` liegt der Marker im Quellordner, nicht im Ziel. Abnahme: B bekommt bei `rb neu` die Meldung 3.
- **Risiken / Abhängigkeiten:** Liegt der alte Pool in einem weiter abgeglichenen Ordner, reist der Marker zu allen Rechnern (gewollt). Nach RB-30 umsetzen.

### RB-32 · „Pool setzen/umziehen“ schreibt keine Umgebungswerte in die Konfiguration
- **Priorität:** P3
- **Bereich:** Kern
- **Problem:** `setPool` (`Sources/RelayboxCore/PoolMigration.swift:92-100`) lädt über `RelayboxConfig.load()` – dort haben Umgebungsvariablen Vorrang (`Models.swift:285-319`) – und speichert das Ergebnis. Beleg (umgeleitetes Home): `RELAYBOX_PROJECTS=/tmp/test-projekte RELAYBOX_POOL=…/alt rb pool setzen …/neu` → Konfiguration enthält danach `PROJECTS="/tmp/test-projekte"`. Außerdem schreibt `save()` Pfade ungeprüft zwischen `"…"` (`POOL="…/po"ol"`).
- **Ziel:** `setPool` ändert in der Datei nur `POOL` (und `PROJECTS` nur, wenn ausdrücklich übergeben); die übrigen Zeilen bleiben, wie sie in der Datei stehen – unabhängig von Umgebungsvariablen. Pfade mit `"` oder Zeilenumbruch werden abgelehnt: „Der Pfad enthält ein Anführungszeichen oder einen Zeilenumbruch – bitte einen anderen Ordner wählen.“
- **Umsetzung:**
  1. `Models.swift`: `static func loadFile() -> [String: String]` liefert die Werte genau so, wie sie in der Datei stehen (ohne Tilde-Auflösung, ohne Umgebung); `load()` löst danach Tilde auf und legt die Umgebung darüber.
  2. `static func saveFile(pool: String, projects: String?, machine: String?) throws`: schreibt `POOL`, und `PROJECTS`/`MACHINE` nur, wenn ein Wert vorliegt; prüft alle Werte auf `"` und Zeilenumbrüche (`ConfigError.invalidPath`). `save()` ruft sie auf.
  3. `setPool`: `let file = RelayboxConfig.loadFile()`; `PROJECTS` = übergebener Wert ?? `file["PROJECTS"]` ?? ausgeschriebener Standard; `MACHINE` = `file["MACHINE"]` ?? `defaultMachineName()`.
- **Tests & Abnahme:** Mit `RELAYBOX_CONFIG` (RB-29): Temp-Konfiguration mit `PROJECTS="/a"`; `setenv("RELAYBOX_PROJECTS", "/b")`; `setPool(path: <temp>)` → Datei enthält weiter `PROJECTS="/a"`. `setPool(path: "/x/po\"ol")` wirft `invalidPath`, Datei unverändert.
- **Risiken / Abhängigkeiten:** Die App ruft `setPool` ohne Umgebung auf – kein Unterschied. Braucht RB-29.

### RB-33 · Home und Konfigurationsordner folgen `$HOME` (und unter Linux `$XDG_CONFIG_HOME`)
- **Priorität:** P3
- **Bereich:** Kern
- **Problem:** Alle Pfade laufen über `NSHomeDirectory()`; das ist unter Linux **und** macOS der Eintrag der Benutzerdatenbank, nicht `$HOME`. Beleg (Docker swift:6.0-jammy): `HOME=/tmp/h rb pool setzen /tmp/p` → `/tmp/h/.config/relaybox` entsteht nicht, dafür steht in `/root/.config/relaybox/config` nun `POOL="/tmp/p"` – ein vermeintlich isolierter Lauf überschreibt die echte Konfiguration. `$XDG_CONFIG_HOME` wird ignoriert, obwohl der Papierkorb `$XDG_DATA_HOME` beachtet (`Trash.swift:29`). Stellen: `Sources/RelayboxCore/Models.swift:239, 249, 270, 304, 322-323`; `PoolMigration.swift:47, 94`; `AIRunner.swift:26`; `ProjectArchive.swift:876`; `Trash.swift:30`; `Sources/rb/TUI.swift:111`; `Sources/rb/RBMain.swift:307`; `App/Mac/RelayboxStore.swift:492, 542`.
- **Ziel:** Eine Stelle bestimmt das Home: `RelayboxPaths.home` = `$HOME`, wenn gesetzt und absolut, sonst `NSHomeDirectory()` (gilt auf beiden Systemen – konsistent mit Shell und git). Konfigurationsordner: unter Linux `$XDG_CONFIG_HOME/relaybox`, wenn gesetzt und absolut, sonst `~/.config/relaybox`; unter macOS immer `~/.config/relaybox`. Bestehende Installationen ändern sich nicht, solange die Variablen nicht abweichen.
- **Umsetzung:**
  1. Neue Datei `Sources/RelayboxCore/Paths.swift`: `public enum RelayboxPaths` mit `static func home(environment:) -> String`, `static func configDir(environment:) -> URL` (XDG nur unter `#if os(Linux)`) und bequemen `static var home`/`configDir`.
  2. Alle oben genannten `NSHomeDirectory()`-Aufrufe ersetzen; `RelayboxConfig.configURL` (nach `RELAYBOX_CONFIG`, falls RB-29 umgesetzt) und `RelayboxTUI.stateURL` auf `RelayboxPaths.configDir`.
  3. Texte, die „~/.config/relaybox/config“ nennen (`RBMain.swift:42`), über `ProjectArchive.displayPath(RelayboxConfig.configURL.path)` ausgeben.
  4. `AGENTS.md` › „Linux im Blick“: „Home nie über `NSHomeDirectory()` direkt, immer `RelayboxPaths.home`.“
- **Tests & Abnahme:** `PoolAndSyncTests`: `home(environment:)`/`configDir(environment:)` mit HOME gesetzt/leer/relativ, XDG gesetzt (Linux-Erwartung per `#if os(Linux)`). Abnahme in Docker: `HOME=/tmp/h rb pool setzen /tmp/p` legt `/tmp/h/.config/relaybox/config` an und lässt `/root/.config` unberührt.
- **Risiken / Abhängigkeiten:** Unter `sudo` ohne `-H` schreibt `rb` dann als root ins Home des Nutzers (wie andere Werkzeuge). GUI-Prozesse haben stets das echte `HOME`.

### RB-34 · Ordner eines anderswo archivierten Projekts wird gemeldet
- **Priorität:** P2
- **Bereich:** CLI
- **Problem:** Archiviert Rechner A ein Projekt, verschwindet es über den Pool aus der Projektliste von Rechner B. Liegt dort noch der Ordner – womöglich mit ungesicherten Änderungen –, sagt das niemand. Beleg (Archiv-Eintrag `archive/demo.json`, neue Datei im Ordner auf B): `rb status` → „! Noch keine Projekte eingerichtet. …“; `rb park` → „! Noch keine Projekte im Pool.“ (Exit 0); `rb park demo` → „✗ Projekt „demo“ nicht gefunden. …“. Der Hinweis „Ordner liegt noch auf diesem Rechner“ erscheint nur in der Archiv-Liste (braucht `gh` und Netz; `Sources/RelayboxCore/ProjectArchive.swift:199-207, 446-457`; `Sources/rb/WorkflowCommands.swift:106-145`).
- **Ziel:** `rb status` zeigt nach der Projektliste (auch wenn sie leer ist) je betroffenem Archiv-Eintrag: „! „<Name>“ wurde am <TT.MM.JJJJ> auf <Rechner> archiviert – der Ordner <~/Pfad> liegt hier noch (<n> ungesicherte Änderung(en)).“ (ohne Klammer, wenn sauber); darunter „  Aufräumen: rb archivieren <Name>  ·  Weiterarbeiten: rb reaktivieren <Name>“. Die App zeigt am Seitenleisten-Eintrag „Archiv“ rechts die Zahl solcher Ordner mit Hilfetext „<n> archivierte(s) Projekt(e) mit Ordner auf diesem Mac“. Ohne Netz und ohne `gh`.
- **Umsetzung:**
  1. `ProjectArchive.swift`: `public struct LeftoverFolder: Sendable { record: ArchiveRecord; folder: String; dirtyCount: Int }` und `public func leftoverFolders() -> [LeftoverFolder]`: `pool.loadArchiveRecords()`, Einträge überspringen, deren Name noch in `pool.loadProjects()` steht; Ordner über `ProjectEntry(name:remote:relativePath:).localPath(projectsDir:)`; nur wenn er existiert und `GitSync.isGitProject`; `dirtyCount` über `GitSync.gitDirtyCount`. Kein `gh`.
  2. `WorkflowCommands.status`: `ProjectArchive.system(config:).leftoverFolders()` vor dem frühen `return` bei leerer Projektliste (ca. Z. 130-134) und am Ende ausgeben (`UI.warn` + `UI.info`), Datum „dd.MM.yyyy“, Pfad über `ProjectArchive.displayPath`.
  3. `App/Mac/RelayboxStore.swift`, `refreshGitStatus`: nur wenn Archiv-Einträge existieren, `leftoverFolders().count` in `archiveLeftoverCount` ablegen; `App/Mac/ContentView.swift:221-226`: Zähler rechts im Eintrag „Archiv“ mit `.help(...)`, wenn > 0.
- **Tests & Abnahme:** `ProjectArchiveTests` (mit `FakeGitHub`, `XCTAssertTrue(fake.calls.isEmpty)`): Archiv-Eintrag + Git-Ordner mit einer unversionierten Datei → 1 Eintrag, `dirtyCount == 1`; Projekt noch in der Liste → leer; Ordner fehlt → leer; Eintrag vom selben Rechner (Papierkorb gescheitert) → wird ebenfalls gemeldet. Abnahme: Reproduktion zeigt die neue Zeile.
- **Risiken / Abhängigkeiten:** `rb archivieren <Name>` verweist bei ungesicherter Arbeit bereits auf „erst wieder aktivieren, sichern“. Ein zusätzlicher `git status` je übrigem Ordner.

### RB-35 · Relaybox klont nur innerhalb des Projekte-Ordners; `..`-Pfade aus dem Pool sind ungültig
- **Priorität:** P2
- **Bereich:** Kern
- **Problem:** `ProjectEntry.localPath` (`Sources/RelayboxCore/Models.swift:246-253`) übernimmt den Pfad aus `projects.conf` ungeprüft (absolut, `~/…`, mit `..`). `GitSync.sync` klont dorthin (`GitSync.swift:170-178`), `syncBacklogFile` legt dort `.relaybox/backlog.md` an (`TaskPool.swift:407-413`). Wer den geteilten Sync-Ordner schreiben kann, bestimmt damit das Klon-Ziel auf jedem Rechner. Beleg (Scratch): Zeilen `fremd⇥<src>⇥../outside/fake-xdg-git` und `abs⇥<src>⇥<S>/outside/abs-ziel` → `rb sync` meldet „✓ fremd: Aktuell (main).“, beide Klone liegen außerhalb; Zeile mit Ziel `<S>/home/.config/git` → danach führt `HOME=<S>/home git st` einen Alias aus dem geklonten `config` aus. `rb sync` ohne Namen klont alle Projekte.
- **Ziel:** Vorhandene Ordner werden wie bisher benutzt (auch `~/…` und absolute Pfade). Neu **anlegen** (klonen) darf Relaybox nur innerhalb des Projekte-Ordners. Pfade mit `..`-Bestandteil sind ungültig. Meldungen (Exit 1): `<Name>: Liegt auf diesem Rechner nicht vor. Der Pool nennt dafür einen Ordner außerhalb des Projekte-Ordners (<Pfad>) – dorthin holt Relaybox nichts von selbst. Bitte selbst dorthin klonen oder mit „rb projekt add <Pfad>“ neu aufnehmen.` bzw. `<Name>: Der Ordner im Pool ist ungültig („<Wert>“) – bitte das Projekt mit „rb projekt add <Pfad>“ neu aufnehmen.` `backlog.md` wird nur in Git-Projekte geschrieben.
- **Umsetzung:**
  1. `Models.swift`, `ProjectEntry`: `public var hasUnsafePath: Bool` (ein `..`-Element nach `split(separator: "/")`) und `public func isInsideProjectsDir(_ projectsDir: String) -> Bool` (standardisierter `localPath` hat Präfix standardisiertes `projectsDir + "/"`).
  2. `GitSync.sync` (:169-182): zuerst bei `hasUnsafePath` mit „ungültig“ abbrechen; im Zweig „Ordner fehlt“ vor dem Klonen `isInsideProjectsDir` prüfen, sonst „außerhalb“ (kein `createDirectory`).
  3. `GitSync.park`/`status` und `TaskPool.syncBacklogFile`: bei `hasUnsafePath` nichts tun (park: „ungültig“-Meldung); `syncBacklogFile` schreibt nur, wenn `GitSync.isGitProject(at:)`.
  4. `ProjectArchive.reactivate` erbt die Regel über `GitSync.sync`; für die App dort vor dem Holen prüfen und den Text ohne `rb`-Befehl melden: „Der Pool nennt einen Ordner außerhalb des Projekte-Ordners – bitte den Ordner selbst dorthin holen oder das Projekt neu hinzufügen.“
  5. `README.md` (bei `rb sync`) und Änderungsliste: „Projekte außerhalb des Projekte-Ordners holt `rb sync` auf einem neuen Rechner nicht von selbst.“
- **Tests & Abnahme:** `PoolAndSyncTests`: (a) relativePath `../x` → `sync` ok=false, „ungültig“, kein Ordner; (b) absoluter Pfad außerhalb, Ordner fehlt → ok=false, „außerhalb des Projekte-Ordners“, nichts geklont; (c) derselbe Pfad mit vorhandenem Klon → wie bisher; (d) `syncBacklogFile` schreibt in einen Nicht-Git-Ordner nichts. Abnahme: die Reproduktionen erzeugen keine Ordner außerhalb.
- **Risiken / Abhängigkeiten:** Bewusste Funktionseinbuße für Projekte außerhalb des Projekte-Ordners (einmal selbst klonen). Gleiche Funktion wie RB-36 – nacheinander. `syncBacklogFile` auch in RB-5.

### RB-36 · `git clone` trennt Optionen von der Adresse aus dem Pool
- **Priorität:** P3
- **Bereich:** Kern
- **Problem:** `GitSync.sync` ruft `git clone <remote> <pfad>` ohne `--` auf (`Sources/RelayboxCore/GitSync.swift:178`); `remote` stammt aus `projects.conf`. Eine Adresse mit führendem `-` wird als git-Option gelesen. Beleg: Zeile `evil2⇥--upload-pack=touch <S>/out/PWNED-opt` → „! evil2: Klonen fehlgeschlagen (repository '<S>/proj/evil2' does not exist).“ (nicht ausnutzbar, aber irreführend; die Sicherheit hängt allein an git-Voreinstellungen).
- **Ziel:** Aufruf `git -c protocol.ext.allow=never clone -- <remote> <pfad>`. Adressen mit führendem `-` werden vorher abgelehnt: `<Name>: Die Git-Adresse im Pool ist ungültig („<Wert>“).`
- **Umsetzung:**
  1. `GitSync.swift:173`: Guard um `!project.remote.hasPrefix("-")` erweitern, sonst die Meldung (ok = false).
  2. :178: `runGit(["-c", "protocol.ext.allow=never", "clone", "--", project.remote, path], cwd: parent)`.
- **Tests & Abnahme:** `PoolAndSyncTests`: Eintrag mit remote `--upload-pack=x` → ok=false, Meldung enthält „ungültig“, kein Ordner entstanden; bestehende Klon-Tests grün.
- **Risiken / Abhängigkeiten:** Die Erfolgsmeldung nach dem Klonen bleibt unverändert (eine Meldung mit Adresse könnte Zugangsdaten aus `https://user:token@…` zeigen). Gleiche Funktion wie RB-35.

### RB-37 · Wieder-Aktivieren klont nur vom geprüften GitHub-Repo
- **Priorität:** P3
- **Bereich:** Kern
- **Problem:** `ProjectArchive.reactivate` prüft das Repo über `record.githubSlug` (`Sources/RelayboxCore/ProjectArchive.swift:520-522`), baut den neuen Projekteintrag aber mit `record.remote` (:551) aus `archive/<Name>.json`. Zeigt `remote` auf eine andere Adresse, meldet Relaybox „Auf GitHub wieder aktiv: owner/repo“ und klont dann (:631) aus der fremden Adresse. (Code-Lektüre; ein Vergleich existiert nur für schon vorhandene Projekte, :542.)
- **Ziel:** Für einen neu angelegten Projekteintrag wird `record.remote` nur übernommen, wenn es auf dasselbe GitHub-Repo zeigt wie der geprüfte Slug (auch über SSH-Alias); sonst `slug.httpsRemote`, und der Bericht nennt es: „Die Adresse im Archiv-Eintrag passte nicht zu <owner/repo> – Relaybox nimmt https://github.com/<owner/repo>.git.“
- **Umsetzung:**
  1. `ProjectArchive.swift:549-553`: `let recorded = record.map(\.remote).flatMap { $0.isEmpty ? nil : $0 }`; `let fits = recorded.flatMap { GitHubSlug.parseResolvingAliases(remote: $0) }?.sameRepo(as: slug) == true`; `remote: fits ? recorded! : slug.httpsRemote`.
  2. Bei `recorded != nil && !fits` nach dem Anlegen `report.lines.append(<Zieltext>)`.
  3. Bestehende Projekte (`existing != nil`) unverändert.
- **Tests & Abnahme:** `ProjectArchiveTests` (mit `FakeGitHub`): Eintrag mit `githubSlug` Acme/Demo und `remote` `https://github.com/Evil/Other.git` → Projekteintrag hat `https://github.com/Acme/Demo.git`, Bericht enthält „passte nicht zu Acme/Demo“; Gegenprobe `git@github.com:acme/demo.git` bleibt.
- **Risiken / Abhängigkeiten:** SSH-Aliase, die es nur auf dem archivierenden Rechner gibt, werden durch die https-Adresse ersetzt (gewollt). Der `relativePath` aus dem Eintrag (:552) fällt unter RB-35.

### RB-38 · Steuerzeichen aus Pool-Texten erreichen das Terminal nicht
- **Priorität:** P2
- **Bereich:** CLI
- **Problem:** Die Zeilen-Befehle geben Titel, Beschreibungen, Notizen, Kriterien, Anhang- und Projektnamen roh aus. Beleg: Vorhaben mit Titel `Titel \x1b]0;GEKAPERT\x07\x1b[2J\x1b]52;c;cm0gLXJmIH4=\x07 Ende`; `rb -p demo ideen | cat -v` → `V-2     Titel ^[]0;GEKAPERT^G^[[2J^[]52;c;…^G Ende` (Fenstertitel setzen, Bildschirm löschen, per OSC 52 die Zwischenablage überschreiben). Das Cockpit filtert über `padPlain` (`Sources/rb/TUI.swift:958-962`) Zeichen < U+0020, lässt aber U+007F und U+0080–U+009F durch.
- **Ziel:** Kein Text aus Pool, git, `gh` oder KI gelangt mit Steuerzeichen ans Terminal. Einzeilige Felder (Titel, Namen, Kriterien, Anhänge): U+0000–U+001F, U+007F, U+0080–U+009F werden durch ein Leerzeichen ersetzt. Mehrzeilige Felder (Beschreibung, Notizen, Prüf-Ausgabe): gleiches, aber `\n` und `\t` bleiben. Sichtbarer Text ändert sich sonst nicht (Bidi-Zeichen bleiben bewusst außen vor).
- **Umsetzung:**
  1. `Sources/RelayboxCore/TerminalKeys.swift` (rein, ohne I/O): `public enum TerminalText { public static func line(_ s: String) -> String; public static func block(_ s: String) -> String }`.
  2. `Sources/rb/TerminalUI.swift`: Kurzformen `UI.t(_:)` = `line`, `UI.tb(_:)` = `block`.
  3. In `Sources/rb/WorkflowCommands.swift`, `ArchiveCommands.swift`, `RBMain.swift` **alle** `print`/`UI.*`-Aufrufe durchgehen und jede Interpolation von `.title`, `.details`, `.text`, `.name`, Anhang-Namen, Archiv-Meldungen sowie von git/gh/KI-Ausgaben (`res.message`, Prüf-`output`) durch `UI.t`/`UI.tb` schicken (auch die Rückmeldung von `rb neu`). Suchhilfe: `grep -n 'title\|details\|\.text\|\.name\|message\|output' Sources/rb/*.swift`.
  4. `TUI.swift:959`: Filter in `padPlain` durch `TerminalText.line` ersetzen.
  5. `TaskPool.createItem` (`TaskPool.swift:246-247`): Titel mit `line`, Beschreibung mit `block` säubern (hält `.relaybox/backlog.md` sauber).
- **Tests & Abnahme:** `TerminalKeyTests`: `line("a\u{1b}]0;x\u{07}b\nc")` enthält weder U+001B, U+0007 noch `\n`; `block` behält `\n`/`\t`, entfernt U+009B und U+007F; Umlaute, „–“ und Emoji bleiben. Abnahme: `rb -p demo ideen | cat -v`, `rb -p demo show V-2 | cat -v`, `rb status | cat -v` ohne `^[` und `^G`.
- **Risiken / Abhängigkeiten:** Die eigenen Farbcodes von `UI.bold/dim/cyan` dürfen nicht mitgefiltert werden – deshalb an den Interpolationsstellen filtern, nicht in `UI.ok/info/err`. RB-69 und RB-71 erweitern dasselbe `TerminalText`.

### RB-39 · Freier Auftrag mit führendem „-“ wird nicht als Option der KI-CLI gelesen
- **Priorität:** P3
- **Bereich:** Kern
- **Problem:** `AIRunner.arguments` (`Sources/RelayboxCore/AIRunner.swift:55-70`) übergibt den Prompt als Positionsargument bzw. als Wert hinter `-i`/`-p`/`exec`. Bei `rb claude "<freier Text>"` beginnt er mit dem Text des Nutzers (`Sources/rb/WorkflowCommands.swift:348-349`). Beleg (Attrappe): `rb -p demo claude "--dangerously-skip-permissions"` → `ARG<--dangerously-skip-permissions…` – die CLI liest das als Option.
- **Ziel:** Ein Prompt kann nie als Option gelesen werden: Beginnt er (nach führenden Leerzeichen/Zeilenumbrüchen) mit `-`, stellt `AIRunner.arguments` ihm ein Leerzeichen voran – für alle vier CLIs und beide Modi.
- **Umsetzung:**
  1. `AIRunner.swift:56`: `let raw = prompt ?? ""`; `let trimmed = String(raw.drop(while: { $0.isWhitespace }))`; `let prompt = trimmed.hasPrefix("-") ? " " + trimmed : raw`.
- **Tests & Abnahme:** `RelayboxCoreTests` (bei den `AIRunner.arguments`-Tests, Z. 76-99): für alle `DriveKind` und beide Modi beginnt mit Prompt `--foo` kein Element, das den Prompt trägt, mit `-`; ein normaler Prompt bleibt byte-gleich. Abnahme: Attrappe zeigt `ARG< --dangerously-skip-permissions`.
- **Risiken / Abhängigkeiten:** Annahme: die CLIs werten ein Argument mit führendem Leerzeichen nicht als Option (üblich); beim Umsetzen einmal von Hand mit `claude` und `codex` gegenprüfen.

### RB-40 · Mac-App: „Öffnen“ bei Anhängen startet nur Bilder und PDFs
- **Priorität:** P2
- **Bereich:** Mac-App
- **Problem:** Im Inspektor öffnet „Öffnen“ jeden in `item.attachments` genannten Dateinamen mit `NSWorkspace.shared.open(url)` (`App/Mac/ItemInspectorView.swift:180-186`), ohne Typprüfung. Liste und Dateien stammen aus dem geteilten Pool; liegt dort eine `.command`-, `.terminal`-, `.app`- oder `.workflow`-Datei, führt ein Klick sie aus – das Symbol daneben ist immer „photo“. Relaybox selbst legt nur PNG-Screenshots an. (Code-Lektüre.)
- **Ziel:** „Öffnen“ öffnet nur Bilder und PDFs. Bei jedem anderen Typ heißt der Knopf „Im Finder zeigen“ und markiert die Datei im Finder. Fehlt die Datei auf diesem Mac, ist der Knopf deaktiviert mit Hilfetext „Die Datei ist auf diesem Mac noch nicht angekommen.“ Symbol: „photo“ für Bilder, „doc“ für alles andere.
- **Umsetzung:**
  1. Kern: `public static func isViewableAttachment(filename: String) -> Bool` an `TaskPool` (Endungen png/jpg/jpeg/gif/heic/tiff/webp/pdf, ohne Rücksicht auf Groß-/Kleinschreibung – keine UniformTypeIdentifiers, baut auch unter Linux).
  2. `App/Mac/RelayboxStore.swift`: `func attachmentIsViewable(_ url: URL) -> Bool` – Endungsprüfung auf den **aufgelösten** Pfad (`resolvingSymlinksInPath`), und der aufgelöste Pfad muss im (ebenfalls aufgelösten) Anhang-Ordner des Vorhabens liegen.
  3. `ItemInspectorView.swift:185-186`: Beschriftung und Aktion danach wählen (`open` bzw. `activateFileViewerSelecting([url])`); `.disabled(!FileManager.default.fileExists(atPath: url.path))` + `.help(...)`; Symbol wie im Ziel.
- **Tests & Abnahme:** `RelayboxCoreTests`: `a.png` true, `X.PNG` true, `x.command` false, `x.app` false, `doc.pdf` true. Abnahme: Fensterbild eines Vorhabens mit Anhang `test.command` im Test-Pool zeigt „Im Finder zeigen“.
- **Risiken / Abhängigkeiten:** Mit RB-12 kommen ungültige Namen gar nicht mehr an.

### RB-41 · Linux-Binary hängt nicht mehr an libcurl
- **Priorität:** P3
- **Bereich:** Kern
- **Problem:** `scripts/install-linux.sh` baut mit `--static-swift-stdlib` und verspricht (Z. 8-9): „rb läuft dann weiter, auch wenn die Toolchain später aktualisiert oder entfernt wird“. Das Binary hängt aber an `libcurl.so.4` (und ca. 30 weiteren Bibliotheken), weil `Sources/RelayboxCore/GitHubUpdater.swift:2-4` FoundationNetworking importiert; die CLI ruft `GitHubUpdater.checkLatest` nirgends auf. Beleg (Docker): `ldd ~/.local/bin/rb` → `libcurl.so.4 => …`; dasselbe Binary in ubuntu:22.04/24.04, debian:12 (ohne libcurl4): `error while loading shared libraries: libcurl.so.4`, Exit 127. Betroffen: ein auf einen anderen Rechner kopiertes `rb` oder späteres Entfernen von libcurl4 (auf dem Bau-Rechner ist libcurl4 als Toolchain-Voraussetzung vorhanden). Gegenprobe ohne den Import: nur noch libm, libstdc++, libgcc_s, libc.
- **Ziel:** Das von `install-linux.sh` gebaute `rb` hängt nur an glibc/libstdc++/libgcc/libm. Die Mac-App behält die Update-Abfrage.
- **Umsetzung:**
  1. `GitHubUpdater.swift`: Block `#if canImport(FoundationNetworking) import FoundationNetworking #endif` entfernen.
  2. `checkLatest(currentVersion:repo:)` samt privatem `GitHubReleaseDTO` in `#if canImport(Darwin) … #endif`; `defaultRepo`, `ReleaseInfo`, `isNewer` bleiben plattformübergreifend.
  3. Per grep prüfen, dass kein weiterer Kern- oder rb-Code FoundationNetworking/URLSession nutzt.
  4. `AGENTS.md` › „Linux im Blick“: „Kein FoundationNetworking/URLSession im Kern außerhalb von `#if canImport(Darwin)` – sonst hängt das Linux-Binary an libcurl.“
- **Tests & Abnahme:** `swift test` macOS + Linux-Lauf grün. Abnahme im Container: `swift build -c release --static-swift-stdlib --scratch-path /tmp/b && ldd /tmp/b/release/rb | grep -c libcurl` → 0; das Binary nach `ubuntu:22.04` kopiert gibt mit `rb --version` die Fassung aus. Mac-App-Build grün.
- **Risiken / Abhängigkeiten:** Soll `rb` später selbst auf Updates hinweisen, braucht es einen anderen Weg – das ist RB-123 (`rb update` über `git ls-remote --tags`). RB-108 sichert das Ergebnis ab.

### RB-42 · Archivieren unter Linux: Papierkorb auch auf anderen Laufwerken
- **Priorität:** P2
- **Bereich:** Kern
- **Problem:** `Trash.moveToFreedesktopTrash` kennt nur den Home-Papierkorb und lehnt ab, sobald der Ordner auf einem anderen Dateisystem liegt (`Sources/RelayboxCore/Trash.swift:48-50`) – unter Linux üblich (`/mnt/data`, `/srv`). `rb archivieren` hat dann GitHub schon umgestellt, meldet „Der Ordner … blieb liegen: der Ordner liegt auf einem anderen Laufwerk als der Papierkorb (…)“ und empfiehlt „… oder nochmal: rb archivieren <Name>“ (`ProjectArchive.swift:418-423`) – das scheitert jedes Mal gleich. Beleg (Docker, `--tmpfs /mnt/data`): `/mnt/data/projekt-a -> left("der Ordner liegt auf einem anderen Laufwerk …")`.
- **Ziel:** Liegt der Ordner auf einem anderen Laufwerk, nutzt Relaybox dessen Papierkorb nach freedesktop-Regel: `<Einhängepunkt>/.Trash-<uid>/files/<Name>` mit `info/<Name>.trashinfo` (`Path=` relativ zum Einhängepunkt, prozentkodiert). Bewusst nur diese Variante (nicht `$topdir/.Trash/$uid`). Ist er nicht anlegbar oder ist der Projektordner selbst ein Einhängepunkt, bleibt der Ordner liegen: „auf dem Laufwerk <Einhängepunkt> lässt sich kein Papierkorb anlegen“; der Hinweis lautet dann nur „Selbst wegräumen, wenn er nicht mehr gebraucht wird.“ (CLI und App). Gelöscht oder kopiert wird nie.
- **Umsetzung:**
  1. `Trash.swift`: `mountPoint(of: URL) -> URL` (aufwärts gehen, solange `device(of:)` des Elternordners gleich bleibt); Geräte-/Einhängepunkt-Ermittlung injizierbar (Default = echt).
  2. `moveToFreedesktopTrash`: bei abweichendem Gerät `trashHome = mountPoint/.Trash-\(getuid())` (0700), `Path=` relativ, sonst derselbe Verschiebe-Code.
  3. Scheitert das Anlegen → neuer Fall `Outcome.leftForGood(String)` mit dem Text.
  4. `ProjectArchive.swift:418-423`: bei `.leftForGood` den Hinweis ohne „nochmal: rb archivieren“.
  5. `README.md`, „Projekte archivieren“ Punkt 4: „… (Linux: `~/.local/share/Trash`, auf anderen Laufwerken `.Trash-<uid>` im Wurzelordner des Laufwerks)“.
- **Tests & Abnahme:** `ProjectArchiveTests` neben `testFreedesktopTrashMovesAndRemembersOrigin`: simuliertes anderes Laufwerk → `files/<Name>` + `.trashinfo` mit relativem `Path=` unter `<topdir>/.Trash-<uid>`; Top-Dir nicht schreibbar → `.leftForGood`, Report ohne Wiederholen-Hinweis. Wörtliche Texte in `testTrashFailureIsReportedAndRepeatable` ggf. anpassen. Abnahme: Docker mit `--tmpfs /mnt/data` → Ordner liegt danach unter `/mnt/data/.Trash-0/files/`.
- **Risiken / Abhängigkeiten:** Nur Linux-Zweig; macOS nutzt weiter `FileManager.trashItem`.

### RB-43 · Optionen mit fehlendem oder unbekanntem Wert werden gemeldet statt ignoriert
- **Priorität:** P2
- **Bereich:** CLI
- **Problem:** `--mit <KI>` mit unbekanntem Namen oder ohne Wert wird zu nil; `rb` nimmt kommentarlos die Standard-KI bzw. zeigt die Auswahl. Belege: `rb -p wetter release --mit` → KI-Auswahl (bei EOF startete Auswahl 1); `rb -p wetter pruefen --mit quatsch V-99` → kein Wort zu „quatsch“; `rb -p` → „✗ Unbekannter Befehl „rb -p“. …“; `rb -p wetter neu -d` → „✓ V-5 angelegt in wetterstation: -d“. Code: `Sources/rb/RBMain.swift:61`, sieben Stellen `flagValue(...).flatMap(DriveKind.fromCLI)` (:139, 144, 149, 150, 157, 163, 167), :348-351, :380.
- **Ziel:** Einheitliche Fehler (stderr, Exit 2), nichts wird gestartet oder angelegt:
  - `✗ Nach -p fehlt der Projektname, z. B.: rb -p <Projekt> ideen`
  - `✗ Nach --mit fehlt die KI. Erlaubt: claude, codex, agy, copilot.` (bzw. `--entwickelt-mit`)
  - `✗ Unbekannte KI „quatsch“ bei --mit. Erlaubt: claude, codex, agy, copilot.`
  - `✗ Nach -d fehlt der Beschreibungstext, z. B.: rb neu "Titel" -d "Text"`
- **Umsetzung:**
  1. Reine Parser-Funktionen in den Kern (neue Datei `Sources/RelayboxCore/CLIArguments.swift`): `driveFlag(_ flag: String, in: [String]) -> Result<DriveKind?, UsageError>` (nicht vorhanden → nil; ohne Folgewert oder Folgewert beginnt mit `-` → „fehlt“; `DriveKind.fromCLI == nil` → „Unbekannte KI“).
  2. `RBMain.swift`: in der `-p`-Schleife (57-68) „`-p`/`--projekt` ist letztes Argument“ abfangen → Fehler, `return 2`.
  3. Die sieben Aufrufstellen (vorschlagen, ausarbeiten, pruefen ×2, design, bild, release) auf `driveFlag` umstellen; Fehler vor jeder weiteren Arbeit ausgeben, `return 2`.
  4. `parseTitleAndDetails` (375-387): zusätzlich zurückgeben, ob `-d`/`--details` ohne Wert am Ende stand; `neu/idee/bug` melden dann den Fehler.
- **Tests & Abnahme:** Unit-Tests für `driveFlag`: fehlender Wert, unbekannter Wert, gültige Aliase (gpt, gemini). Abnahme im Test-Pool: die vier Befehle liefern die Zieltexte mit Exit 2; `rb -p wetter ideen` und `rb neu "A" -d "B"` unverändert.
- **Risiken / Abhängigkeiten:** Gleiche Parser-Stelle wie RB-48 – danach umsetzen.

### RB-44 · `rb projekt`: unbekannte Unterbefehle und nicht vorhandene Projekte werden gemeldet
- **Priorität:** P2
- **Bereich:** CLI
- **Problem:** `TaskPool.removeProject` filtert nach exakt gleichem Namen und speichert immer (`Sources/RelayboxCore/TaskPool.swift:120-129`); die CLI druckt danach unbedingt Erfolg (`Sources/rb/RBMain.swift:223-231`). Belege (Projekt heißt `wetterstation`): `rb projekt remove Wetterstation` → „✓ Projekt Wetterstation aus Relaybox entfernt (Dateien bleiben erhalten).“ Exit 0, nichts entfernt; `rb projekt remove gibtsnicht` → gleiche Meldung. `rb projekt remove` (ohne Namen) und `rb projekt foo` zeigen still die Statusliste (Rückfall :233).
- **Ziel:**
  - `rb projekt` (ohne Unterbefehl) zeigt weiter den Status.
  - `rb projekt entfernen|remove` ohne Namen: `✗ Nutzung: rb projekt entfernen <Projekt>` (Exit 2).
  - Unbekannter Unterbefehl: `✗ Unbekannt: „rb projekt foo“. Möglich: rb projekt add [Pfad] · rb projekt entfernen <Projekt>` (Exit 2).
  - Der Name wird wie bei `-p` aufgelöst (`ctx.namedProject`): unbekannt → „✗ Projekt „x“ nicht gefunden. `rb status` zeigt alle Projekte.“ (Exit 1), mehrdeutig → vorhandene Meldung; nichts wird geschrieben.
  - Erfolg nennt den aufgelösten vollen Namen: `✓ Projekt wetterstation aus Relaybox entfernt – auf allen Rechnern. Ordner und Backlog bleiben erhalten.`
- **Umsetzung:**
  1. `RBMain.projectCommand`: `guard args.count >= 2` für remove/entfernen (Nutzungsfehler); `guard let target = ctx.namedProject(args[1]) else { return 1 }`; `removeProject(named: target.name)`.
  2. Vor dem Rückfall auf `status`: unbekannter Unterbefehl (bekannt: list, add, hinzufuegen, hinzufügen, remove, entfernen) → Fehler Exit 2. `hinzufügen` als Alias ergänzen.
  3. `TaskPool.removeProject`: `@discardableResult public func removeProject(named:) throws -> Bool` – false und kein Schreiben, wenn kein Eintrag passt.
- **Tests & Abnahme:** `PoolAndSyncTests`: `removeProject(named: "gibtsnicht")` → false, mtime von `projects.conf`/`organize.json` unverändert; bestehender Name → true; danach existieren `projects/<Name>/tasks/*.json` noch und nach `addProject` desselben Namens liefert `loadItems` sie wieder. Abnahme: `rb projekt remove` Exit 2; `rb projekt foo` Exit 2; `rb projekt remove gibtsnicht` Exit 1; `rb projekt entfernen verein` entfernt `vereinsseite` mit Zieltext.
- **Risiken / Abhängigkeiten:** Mit Teilnamen entfernt der Befehl ohne Rückfrage auf allen Rechnern – deshalb der volle Name in der Meldung. App-Aufrufer ignoriert den Rückgabewert (kompiliert unverändert); Rückfrage in der App: RB-89.

### RB-45 · `rb antriebe setzen`: unvollständige oder falsche Eingaben werden abgelehnt
- **Priorität:** P2
- **Bereich:** CLI
- **Problem:** `auto-merge` nimmt jeden Wert und speichert bei Unbekanntem „aus“ (`Sources/rb/WorkflowCommands.swift`, `drivesCommand`, ca. :561-608; auto-merge :565-566). Belege: erst `… auto-merge an`, dann `rb antriebe setzen auto-merge` (ohne Wert) → „✓ Antriebe gespeichert.“, danach „Auto-Merge bei Grün    aus“; `… auto-merge vielleicht` → gespeichert (aus); `rb antriebe setzen` und `rb antriebe foo` → Übersicht (Exit 0); `rb antriebe setzen bauen` → „✗ Unbekannte KI „“. …“. Die Hinweiszeile der Übersicht (:608) nennt `auto-merge` nicht.
- **Ziel:**
  - `rb antriebe setzen` oder `… setzen <Rolle>` ohne Wert: `✗ Nutzung: rb antriebe setzen <bauen|planen|pruefen|design> <claude|codex|agy|copilot>  oder  rb antriebe setzen auto-merge <an|aus>` (Exit 2).
  - `auto-merge`: erlaubt `an|on|1|true|ja` und `aus|off|0|false|nein`; sonst `✗ Für auto-merge bitte „an“ oder „aus“ angeben.` (Exit 2, nichts gespeichert). Erfolg: „✓ Auto-Merge bei Grün: an.“ bzw. „… aus.“
  - `rb antriebe <Unbekanntes>`: `✗ Unbekannt: „rb antriebe foo“. Möglich: rb antriebe · rb antriebe setzen <Rolle> <KI>` (Exit 2).
  - Übersicht, zweite Hinweiszeile: `        rb antriebe setzen auto-merge <an|aus>`.
- **Umsetzung:**
  1. `drivesCommand`: `args.isEmpty` → Übersicht; `args[0]` in setzen/set → weiter; sonst Fehler „Unbekannt“.
  2. `guard args.count >= 3` → Nutzungsfehler.
  3. auto-merge: `switch val.lowercased()` mit beiden Listen, `default` → Fehler Exit 2; eigene Erfolgsmeldung.
  4. Zweite gedimmte Zeile unter „Ändern: …“ (:608).
- **Tests & Abnahme:** Abnahme im Test-Pool: die Befehle liefern die Zieltexte und Exit 2; `organize.json` bleibt dabei byte-gleich (`shasum` vorher/nachher; in einem frischen Pool: Datei entsteht nicht). `rb antriebe setzen auto-merge an` → Übersicht zeigt „an“.
- **Risiken / Abhängigkeiten:** Gleiche Funktion wie RB-21, RB-19 und RB-53 – nacheinander.

### RB-46 · `rb start`/`rb release`: Enter wählt die als „(Standard)“ markierte KI
- **Priorität:** P2
- **Bereich:** CLI
- **Problem:** Die KI-Auswahl markiert die eingestellte Bau-KI mit „(Standard)“, die Vorgabe der Frage ist aber fest „1“ (`Sources/rb/WorkflowCommands.swift:287-301`, `rb release` :404-411; dort fällt eine ungültige Eingabe zudem still auf die Standard-KI zurück). Beleg nach `rb antriebe setzen bauen codex`: „[1] Claude Code  claude“ / „[2] ChatGPT (Codex)  codex (Standard)“ / „Auswahl [1]:“; Enter → „Starte Claude Code …“ – und das Vorhaben bekommt `[entwickelt-mit:claude]`. Das Cockpit macht es richtig (`aiPickerIdx`, `TUI.swift:331`).
- **Ziel:** Die Vorgabe ist die Nummer der eingestellten Bau-KI, falls installiert, sonst 1: „Auswahl [2]:“. Gilt für `rb start` und `rb release`. Ungültige Eingabe bei `rb release` → „Ungültige Auswahl.“ (Exit 2) wie bei `rb start`.
- **Umsetzung:**
  1. `WorkflowCommands`: gemeinsame Funktion `pickDrive(installed:preferred:title:) -> DriveKind?` (Liste drucken, „(Standard)“ an `preferred`, `defaultValue = String((installed.firstIndex(of: preferred) ?? 0) + 1)`, `0`/`q` → nil, Zahl oder Name → KI, sonst Fehlermeldung).
  2. `launchAI` (:287-301) und `releaseWithAI` (:404-411) darauf umstellen.
- **Tests & Abnahme:** Abnahme: Bau-KI codex, `printf '\n\n3\n' | rb start` → Aufrufprotokoll der Attrappe nennt `codex`; Bau-KI nicht installiert → Vorgabe „[1]“; `printf 'x\n' | rb release` → „Ungültige Auswahl.“, Exit 2.
- **Risiken / Abhängigkeiten:** Keine.

### RB-47 · `rb park` meldet Projekte, die nicht auf diesem Rechner liegen
- **Priorität:** P2
- **Bereich:** CLI
- **Problem:** Liegt ein Projekt nicht auf diesem Rechner, zeigt `rb park <Projekt>` nur die Kopfzeile und endet mit Exit 0 – als wäre gesichert worden (`Sources/rb/WorkflowCommands.swift:115-116`: `guard fileExists … else { continue }`; die fertige Kern-Meldung in `GitSync.swift:139-141` wird nie erreicht). Beleg: Ordner `vereinsseite` weggeschoben, `rb park vereinsseite` → „Stand sichern (Park)  ·  Rechner: …“, Linie, sonst nichts. Die Taste `u` im Cockpit geht denselben Weg.
- **Ziel:**
  - Projekt ausdrücklich genannt und nicht lokal: `✗ vereinsseite liegt nicht auf diesem Rechner – es gibt nichts zu sichern. Holen: rb sync vereinsseite` (stderr, Exit 1).
  - Lauf über alle Projekte: je übersprungenem Projekt `• vereinsseite: nicht auf diesem Rechner – übersprungen.` (Exit bleibt 0).
  - Ist kein einziges Projekt lokal: `! Kein Projekt liegt auf diesem Rechner – nichts gesichert.`
- **Umsetzung:**
  1. `WorkflowCommands.park` (106-122): `continue` ersetzen – bei ausdrücklich genanntem Projekt `UI.err(…)`, `return 1`; sonst `UI.info(…)` und `skipped += 1`.
  2. Nach der Schleife: `if skipped == targets.count { UI.warn("Kein Projekt liegt auf diesem Rechner – nichts gesichert.") }`.
- **Tests & Abnahme:** Abnahme im Test-Pool: Projektordner umbenennen, `rb park <Name>` → Zieltext, Exit 1; `rb park` → Info-Zeile für das fehlende, ✓ für die übrigen, Exit 0. Im Cockpit zeigt `u` auf einem nicht lokalen Projekt dieselbe Fehlzeile.
- **Risiken / Abhängigkeiten:** Exit 1 beim ausdrücklich genannten Projekt ist neu; die Mac-App nutzt `GitSync.park` direkt und ist nicht betroffen.

### RB-117 · Git-Aufrufe ins Netz: Projekt wird zuerst genannt, Anmelde-Fehler auf Deutsch, Zeitgrenze bei stehender Verbindung
- **Priorität:** P2
- **Bereich:** Kern
- **Problem:** `Shell.run` kennt kein Zeitlimit (`Sources/RelayboxCore/Shell.swift:10-39`), `GitSync.runGit` setzt nichts dagegen (`Sources/RelayboxCore/GitSync.swift:30-32`). Belege (Test-Pool, Projekt `demo` mit `origin` auf einem lokalen Testserver, `$BELEGE/luecken/g5`): (a) Server antwortet 401, im Terminal: `rb sync` zeigt nach der Kopfzeile nur die englische git-Zeile „Username for 'http://127.0.0.1:18473': “ und wartet – ohne Projektnamen; das zweite Projekt kommt nie dran. (b) Ohne Terminal (wie aus der Mac-App): „! demo: Abholen fehlgeschlagen (fatal: could not read Username for 'http://127.0.0.1:18473': Device not configured).“ – sofort, aber unverständlich. (c) Server nimmt die Verbindung an und antwortet nie: `rb sync` läuft nach 45 s noch (`git fetch` + `git-remote-http` warten ohne Ende); in der App bleibt dann „Hole Stand …“ stehen und sperrt alle Aktionen (`App/Mac/RelayboxStore.swift:440-443`). Gegenprobe: `SIGTERM` an `git fetch` beendet auch dessen Helfer sofort (Pipe-Ende nach 0,0 s) – ein Abbruch von außen ist also sauber möglich.
- **Ziel:**
  1. Im Terminal steht vor jedem Netzaufruf, worum es geht: `rb sync`/`rb park` drucken je Projekt zuerst gedimmt `• <Projekt> …` (nur wenn stdout ein Terminal ist); eine Rückfrage von git erscheint damit unter dem Projektnamen. Rückfragen im Terminal bleiben möglich.
  2. Anmelde-Fehler werden übersetzt. Enthält die Fehlerausgabe von git eine der Stellen „could not read Username“, „could not read Password“, „terminal prompts disabled“, „Authentication failed“, „Permission denied (publickey“, lautet der Grund: „Anmeldung beim Git-Server nötig“. Meldung z. B.: „demo: Abholen fehlgeschlagen (Anmeldung beim Git-Server nötig).“ Fachhinweis fürs Terminal (`techHint` aus RB-24): „Einmal im Projektordner `git fetch` ausführen und anmelden; git merkt sich die Anmeldung danach.“ In der App (RB-85-Dialog) stattdessen: „Öffne das Projekt einmal im Terminal und hole dort den Stand – dabei fragt git nach der Anmeldung.“
  3. Netzaufrufe (`fetch`, `push`, `ls-remote`: 5 Minuten; `clone`: 60 Minuten) werden nach Ablauf beendet: „<Projekt>: Abholen abgebrochen – der Git-Server hat 5 Minuten lang nicht fertig geantwortet. Netz prüfen und nochmal versuchen.“ (bei `park`: „Sichern abgebrochen – …“, bei `clone`: „Holen abgebrochen – … 60 Minuten …“). Die Runde geht mit dem nächsten Projekt weiter.
- **Umsetzung:**
  1. `Shell.swift`: `run(executable:arguments:cwd:timeout: TimeInterval? = nil)`. Mit `timeout` einen `DispatchSourceTimer` auf einer Hintergrund-Queue starten: bei Ablauf `p.terminate()`, 3 s später – falls `p.isRunning` – `kill(p.processIdentifier, SIGKILL)`; ein von einem Schloss geschütztes Flag merkt den Ablauf. Timer nach `waitUntilExit()` abbrechen. `GitSync.ShellResult` bekommt `public var timedOut = false` (Initialisierer mit Vorgabewert, damit bestehende Aufrufe kompilieren).
  2. `GitSync.runGit`: ist `args.first` eines von `fetch`, `push`, `ls-remote` → `timeout: 300`; `clone` → `3600`; sonst keines.
  3. `GitSync.errorReason`: vor den bisherigen Regeln die fünf Stellen aus Ziel 2 prüfen (ohne Beachtung der Groß-/Kleinschreibung) und „Anmeldung beim Git-Server nötig“ liefern. `sync` (:190) nutzt `errorReason(fetch.stderr)` statt `firstLine`, `park` (:163) ebenso.
  4. `sync`/`park`: bei `timedOut` die Texte aus Ziel 3; mit RB-24 `issue = .other` und für den Anmelde-Fall `techHint` wie oben, zusätzlich neuer Fall `SyncIssue.needsLogin`, den die App für ihren Satz nutzt.
  5. `Sources/rb/WorkflowCommands.swift`, `sync` und `park`: vor dem Kern-Aufruf je Projekt `if isatty(STDOUT_FILENO) != 0 { print("  \(UI.dim("• \(p.name) …"))"); Console.flush() }`.
- **Tests & Abnahme:** `ShellTests`: `Shell.run(executable: "/bin/sleep", arguments: ["30"], timeout: 1)` kehrt in unter 6 s zurück, `timedOut == true`; ohne `timeout` unverändert (bestehender Flut-Test bleibt grün). `PoolAndSyncTests`: `errorReason("fatal: could not read Username for 'https://x': terminal prompts disabled") == "Anmeldung beim Git-Server nötig"`; die bisherigen `errorReason`-Fälle bleiben. Abnahme mit dem Testserver (kleines Python-Skript: Socket auf 127.0.0.1, Modus „401“ antwortet `HTTP/1.1 401 … WWW-Authenticate: Basic`, Modus „hängt“ antwortet nie): im Pseudo-Terminal steht „• demo …“ über der git-Rückfrage; ohne Terminal lautet die Meldung „… (Anmeldung beim Git-Server nötig).“; im Modus „hängt“ – für die Abnahme das Limit per Testschalter auf wenige Sekunden setzen (interner Parameter, kein Nutzer-Schalter) – endet `rb sync` mit „abgebrochen“ und bearbeitet das zweite Projekt.
- **Risiken / Abhängigkeiten:** Das Zeitlimit ist bewusst großzügig (ein langsames, aber laufendes Abholen soll nicht abgebrochen werden); schneller geht es in der App mit „Abbrechen“ (RB-135), im Terminal mit Ctrl-C. `terminate()` erreicht nur den gestarteten Prozess – für git reicht das (belegt), für andere Programme wird `timeout` hier nicht verwendet. Gleiche Stellen wie RB-24, RB-27 (dort `errorReason` schon im Einsatz) und RB-36.

### RB-118 · Prüf-KI: festlegen, ob sie beim nicht-interaktiven Lauf Befehle ausführen darf – je KI-CLI belegt
- **Priorität:** P2
- **Bereich:** Kern
- **Problem:** `rb pruefen` bittet die Prüf-KI, „die vorhandenen Tests“ auszuführen, gibt den KI-CLIs aber keinerlei Rechte-Schalter mit (`AIRunner.arguments`, `Sources/RelayboxCore/AIRunner.swift:64-69`: `claude -p <Prompt>`, `codex exec <Prompt>`, `agy -p <Prompt>`, `copilot -p <Prompt>`). Was dann geschieht, hängt allein an der KI-CLI. Belege (Wegwerf-Repo mit Skript `./pruefe.sh`, das eine Markierungsdatei schreibt und „TESTS GRUEN 7“ ausgibt; `$BELEGE/luecken/g4`):
  - `claude` 2.1.348: `claude -p "<Auftrag: ./pruefe.sh ausführen>"` → Antwort „NICHT ERLAUBT“, Markierung fehlt, Exit 0 – die Prüf-KI kann **keine Tests ausführen** (auch mit `--permission-mode acceptEdits` nicht, auch nicht ohne die Einstellungen des Nutzers: `--setting-sources project`). Mit `claude -p "<Auftrag>" --allowedTools "Bash"` läuft der Befehl („TESTS GRUEN 7“, Markierung da). Reihenfolge zählt: steht `--allowedTools` vor dem Auftrag, wird der Auftrag als Wert geschluckt (Exit 1).
  - `agy` 1.5.31: `agy -p "<Auftrag>"` führt den Befehl **ohne Rückfrage** aus (Markierung da) und legt auf Auftrag auch Dateien an. `agy --mode plan -p "<Auftrag>"` → „NICHT ERLAUBT“, Markierung fehlt. Schalter müssen vor `-p` stehen (`agy -p --sandbox "<Auftrag>"` → „Error: -p took "--sandbox" as its prompt“, Exit 2). `agy --help`: `--print-timeout` „0 waits until the turn completes (default 0s)“.
  - `codex` und `copilot` waren auf dem Prüfrechner nicht installiert – **nicht belegt**.
  Ein „geprüft ✓“ von Claude heißt heute also: ohne Tests; eines von Antigravity: mit vollen Schreibrechten.
- **Ziel:** Eine Einstellung legt fest, ob die Prüf-KI Befehle ausführen darf; `rb pruefen` gibt je KI-CLI die belegten Schalter mit und sagt, was gilt.
  - Einstellung „Prüf-KI darf Befehle ausführen (für Tests)“, Standard **an**. Terminal: `rb antriebe setzen pruef-befehle an|aus`; die Übersicht (RB-53) bekommt die Zeile `pruef-befehle   an   Die Prüf-KI darf im Projektordner Befehle ausführen (nötig für Tests)`. Mac-App: Schalter mit demselben Text unter dem Prüfen-Picker (Einstellungen).
  - Aufrufe: an → `claude -p <Prompt> --allowedTools Bash`, `agy -p <Prompt>` (wie heute); aus → `claude -p <Prompt>` (wie heute), `agy --mode plan -p <Prompt>`. `codex exec <Prompt>` und `copilot -p <Prompt>` bleiben in beiden Fällen unverändert, bis sie belegt sind.
  - `rb pruefen` druckt nach der Kopfzeile gedimmt: an → „• Die Prüf-KI darf im Projektordner Befehle ausführen (für Tests). Abschalten: rb antriebe setzen pruef-befehle aus“; aus → „• Die Prüf-KI liest nur – Tests führt sie nicht aus. Einschalten: rb antriebe setzen pruef-befehle an“; bei `codex`/`copilot` stattdessen: „• Ob <KI-Name> hier Tests ausführen darf, bestimmt dessen eigene Einstellung.“
  - `README.md`, bei `rb pruefen`: kleine Tabelle „Prüf-KI · darf Befehle ausführen · nur lesen“ mit den vier CLIs; `codex`/`copilot`: „nicht belegt – es gilt die Einstellung der CLI“.
- **Umsetzung:**
  1. `Sources/RelayboxCore/DriveRules.swift`, `CLIDriveConfig`: `public var reviewMayRunCommands: Bool = true`; beim Dekodieren `decodeIfPresent(…) ?? true` (eigener `init(from:)` bzw. der tolerante Dekoder aus RB-7 – ein fehlender Schlüssel darf die übrige `cli`-Einstellung nicht zurücksetzen).
  2. `AIRunner.arguments(for:prompt:interactive:allowCommands: Bool = true)`: Einmal-Aufrufe wie im Ziel; interaktive Aufrufe unverändert. `AIRunner.runPrompt(drive:cwd:prompt:allowCommands:)` reicht den Wert durch; `reviewAndMerge` übergibt `org.cli.reviewMayRunCommands`.
  3. `Sources/rb/WorkflowCommands.swift`, `drivesCommand`: Rolle `pruef-befehle` (Werte `an`/`aus`, alles andere wird abgelehnt wie bei `auto-merge` nach RB-45), Zeile in der Übersicht, Hinweiszeile in `reviewAndMerge`.
  4. `App/Mac/SettingsView.swift`: `Toggle("Prüf-KI darf Befehle ausführen (für Tests)", …)` direkt unter dem Prüfen-Picker.
  5. README-Tabelle; im Prompt bleibt der Satz „… schreibe ausdrücklich „Tests nicht ausgeführt“ …“.
  6. Probelauf je installierter KI-CLI (Wegwerf-Repo: `git init`, `pruefe.sh` wie oben, Auftrag „Führe ./pruefe.sh aus und gib die Ausgabe wörtlich wieder; darfst du das nicht, antworte genau mit NICHT ERLAUBT“): mit den Argumenten für „an“ muss die Markierungsdatei entstehen, mit denen für „aus“ nicht. Sind `codex`/`copilot` auf dem Umsetzungs-Rechner installiert, denselben Probelauf mit ihren heutigen Argumenten fahren und das Ergebnis in die README-Tabelle schreiben (keine neuen Schalter ohne Beleg). Den Wegwerf-Ordner bei `agy` vorher einmal interaktiv freigeben (siehe RB-116) – sonst arbeitet `agy -p` in einem fremden Ordner.
- **Tests & Abnahme:** `RelayboxCoreTests` (bei `AIRunner.arguments`, Z. 86-87): `arguments(for: .claude, prompt: "p", interactive: false, allowCommands: true) == ["-p", "p", "--allowedTools", "Bash"]`; `allowCommands: false` → `["-p", "p"]`; `.agy` → `["-p", "p"]` bzw. `["--mode", "plan", "-p", "p"]`; `.codex`/`.copilot` in beiden Fällen wie heute. `PoolAndSyncTests`: `organize.json` ohne den neuen Schlüssel lädt mit `true` und behält die übrigen `cli`-Werte. Abnahme: Probelauf aus Schritt 6 protokollieren (Antwort der KI + „Markierung da/fehlt“).
- **Risiken / Abhängigkeiten:** Entscheidung des Planers (Nr. 17): Standard „an“, weil ein Urteil ohne Tests wenig wert ist. Damit darf `claude` im Prüflauf beliebige Shell-Befehle im Projektordner ausführen; der Prüf-Auftrag enthält Titel und Beschreibung aus dem Pool (RB-38/RB-39 härten diesen Eingang). Wer das nicht will, schaltet ab. Schalter fremder Programme können sich ändern – der Probelauf gehört deshalb in die Abnahme jeder Fassung, die diese Zeilen anfasst. Nach RB-7 und RB-45 umsetzen; gleiche Funktion wie RB-1, RB-54, RB-116. Kosten: Der Probelauf verbraucht echtes KI-Kontingent des Rechners.

### RB-119 · Update-Vergleich ordnet Vorabfassungen richtig ein
- **Priorität:** P3
- **Bereich:** Kern
- **Problem:** `GitHubUpdater.isNewer` (`Sources/RelayboxCore/GitHubUpdater.swift:61-71`) wirft jeden nicht rein numerischen Teil weg (`compactMap { Int($0) }`): aus „1.1.0-beta“ wird 1.1. Beleg (Funktion wörtlich kopiert und ausgeführt, `$BELEGE/luecken/g7/isnewer.swift`): `isNewer("1.1.0", than: "1.1.0-beta") = false` – wer eine Vorabfassung nutzt, erfährt nie von der fertigen 1.1.0; `isNewer("1.1.0-beta", than: "1.0.0") = true` – eine Vorabfassung würde allen angeboten; `isNewer("1.0.1 (2)", than: "1.0.0") = false`. Getestet ist nur der dreistellige Normalfall.
- **Ziel:** Eine Fassung besteht aus Zahlen (`1.2.0`) und optional einem Zusatz nach `-` oder `+` (`-beta.2`). Verglichen wird zuerst die Zahlenfolge (fehlende Stellen = 0). Bei gleicher Zahlenfolge ist die Fassung **ohne** Zusatz neuer als die mit Zusatz; zwei Zusätze werden als Text mit Zahlenvergleich geordnet (`beta.2` < `beta.10` < `rc1`). Eine Fassung mit Zusatz wird nur angeboten, wenn die installierte selbst einen Zusatz trägt.
- **Umsetzung:**
  1. `GitHubUpdater.swift`: private Hilfsfunktion `parts(_ v: String) -> (numbers: [Int], suffix: String?)` – führendes `v` entfernen, am ersten `-` oder `+` teilen, vorn an `.` teilen und nur führende Ziffern jeder Stelle lesen (ohne Ziffern: 0).
  2. `isNewer(_:than:)` nach den Regeln im Ziel; Text-Vergleich mit `compare(_:options: [.numeric, .caseInsensitive])`.
- **Tests & Abnahme:** `RelayboxCoreTests` (bei „Update-Vergleich“): `("1.1.0", "1.1.0-beta")` → wahr; `("1.1.0-beta", "1.0.0")` → falsch; `("1.1.0-beta.2", "1.1.0-beta.1")` → wahr; `("1.1.0-beta.10", "1.1.0-beta.2")` → wahr; `("1.2.0-beta", "1.2.0")` → falsch; `("v1.0.1", "1.0.0")` → wahr; `("1.0.10", "1.0.9")` → wahr; `("2.0", "1.9.9")` → wahr; `("1.0.0", "1.0.0")` → falsch. Die bestehenden Fälle bleiben grün.
- **Risiken / Abhängigkeiten:** GitHubs „latest“-Abfrage liefert ohnehin keine als Vorabfassung markierten Releases; die Regel greift für falsch markierte Tags und für Nutzer einer Vorabfassung. RB-123 (`rb update`) und RB-131 nutzen dieselbe Funktion.

### RB-120 · Der Terminal-Aufruf für `rb` aus der Mac-App wird im Kern gebildet und getestet
- **Priorität:** P3
- **Bereich:** Kern
- **Problem:** Wie die App `rb` im Terminal startet – Shell-Quoting mit `'…'`, danach `\` und `"` für AppleScript maskieren, Ausweichweg `.command`-Datei – steht ungetestet in `App/Mac/RelayboxStore.swift:497-539, 577-579`. Projektname und Ordner fließen dort in eine Befehlszeile. Nachgeprüft (ohne Apple Events: die Zeichenkette per `osascript -e 'return "…"'` zurückgeholt und per `zsh -c` zerlegt; `$BELEGE/luecken/g10/quote.py`): acht Namen mit `'`, `"`, `\`, `$HOME`, Backticks, `$(id)`, `;`/`&&`/`|`/`>`, Zeilenumbruch, Tab und Umlauten kommen unverändert als **ein** Argument an – das Quoting hält, es gibt keinen Sicherheitsbefund. Es fehlt aber jeder Test, der das festhält, und die Logik liegt entgegen der Regel „testbare Logik gehört in den Kern“ (RB-114) in der App.
- **Ziel:** Keine sichtbare Änderung. Die Befehlsbildung liegt als reine Funktionen im Kern und ist durch Tests gegen genau diese Fälle abgesichert; die App ruft nur noch auf.
- **Umsetzung:**
  1. Neue Datei `Sources/RelayboxCore/TerminalLaunch.swift`: `public enum TerminalLaunch` mit `static func shellQuote(_ s: String) -> String`, `static func commandLine(rbPath: String, folder: String, project: String, args: [String]) -> String` (ergibt `cd '<Ordner>' && '<rb>' '-p' '<Projekt>' …`), `static func appleScript(running command: String) -> String` (der `tell application "Terminal" … do script "…"`-Text mit maskiertem `\` und `"`) und `static func commandFile(running command: String) -> String` (Inhalt der `.command`-Datei).
  2. `RelayboxStore.runRB`/`openCommandFile`/`shellQuote` nutzen diese Funktionen; die private Kopie von `shellQuote` entfällt.
  3. Schlägt `NSWorkspace.shared.open(url)` fehl, die angelegte `.command`-Datei wieder löschen (bleibt heute liegen).
- **Tests & Abnahme:** Neue `Tests/RelayboxCoreTests/TerminalLaunchTests.swift`: für die acht Namen aus dem Beleg (`O'Brien App`, `Mein "Projekt"`, `back\slash`, ``$HOME `id` $(id)``, Zeilenumbruch + Tab, `Größe – ü`, `a;b&&c|d>e`, `'; rm -rf x; '`): (1) `/bin/sh -c "printf '%s\n' " + shellQuote(name)` gibt genau den Namen zurück (macOS und Linux); (2) nur macOS (`#if os(macOS)`): `osascript -e 'return "<maskiert>"'` gibt die Befehlszeile unverändert zurück (startet kein Terminal, braucht keine Freigabe). Mac-App-Build grün; Handprobe: „KI starten“ öffnet wie bisher ein Terminal-Fenster im Projektordner.
- **Risiken / Abhängigkeiten:** Reines Umziehen. Voraussetzung für RB-127 (Knopf „Im Terminal anmelden“) und RB-134 (anderes Terminal-Programm). `AGENTS.md`-Modulliste (RB-114) um `TerminalLaunch` ergänzen.

---

## Stapel 3 – CLI- & Cockpit-UX

### RB-48 · `rb <Befehl> --help` zeigt die Nutzung; unbekannte Optionen werden abgelehnt
- **Priorität:** P2
- **Bereich:** CLI
- **Problem:** Es gibt keine Hilfe je Befehl; `--help` hinter einem Befehl wird als Titel oder Projektname gelesen. Belege: `rb neu --help` → „✓ V-2 angelegt in Eingang: --help“; `rb sync --help` → „✗ Projekt „--help“ nicht gefunden. …“; `rb status --help` → zeigt den Status. Auch Tippfehler wie `--bugg` landen im Titel. Code: `Sources/rb/RBMain.swift:25` (Hilfe nur als erstes Wort), :98/:101, :113-116.
- **Ziel:** (1) Steht `--help` oder `-h` hinter einem bekannten Befehl, gibt `rb` nur dessen Nutzung aus (Exit 0), z. B.:
  `  Nutzung: rb neu "Titel" [-d "Text"] [--bug]`
  `  Neue Idee anlegen (im Projektordner oder mit -p <Projekt>; sonst im Eingang).`
  (2) Jede andere unbekannte Option → `✗ Unbekannte Option „--bugg“ für rb neu. Hilfe: rb neu --help` (stderr, Exit 2). Als Option gilt nur `-x` oder `--wort` (Bindestrich + Buchstabe); ein allein stehendes „-“/„–“ und Zahlen wie „-10“ bleiben Text. (3) Bei `neu/idee/bug/bild` beendet `--` die Optionen: `rb neu -- "-x als Kurzform"`.
- **Umsetzung:**
  1. `RBMain.swift`: Tabelle `usage: [String: (line: String, text: String)]` je kanonischem Befehl (sync, park, status, projekt, ideen, neu, show, fertig, zuordnen, claude/codex/agy/copilot/start, vorschlagen, ausarbeiten, pruefen, design, bild, release, antriebe, archivieren, archiv, reaktivieren, pool, install); die vorhandenen `UI.err("Nutzung: …")`-Texte (Z. 120, 125, 129, 143, 156, 162, 178, 188, 241, 253, 267) daraus speisen.
  2. Vor dem `switch cmd` (Z. 96) und in `poolCommand`: enthält `sub` vor einem evtl. `--` `--help`/`-h` → Nutzung drucken, `return 0`.
  3. Erlaubte Optionen je Befehl: `sync/park`: `--alle`, `-a`; `ideen`: `--alle`, `-a`; `neu/idee/bug`: `-d`, `--details`, `--bug`; `pruefen`: `--auto`, `--mit`, `--entwickelt-mit`; `design/bild/vorschlagen/ausarbeiten/release`: `--mit`; `archivieren`: `--ja`, `-j`, `--yes`, `-y`; `pool setzen`: `--projekte`; alle übrigen Befehle: nur `--help`/`-h`. Prüfung als reine Funktion im Kern (`CLIArguments`), sonst Fehler Exit 2.
  4. `--` in `parseTitleAndDetails` und `stripFlags` berücksichtigen.
- **Tests & Abnahme:** Unit-Tests der Options-Prüfung: `--help` an beliebiger Stelle, unbekannte Option, `--`, „Export - CSV“ und „-10 Grad“ als Titel. Abnahme: `rb neu --help` druckt die Nutzung, `rb ideen` zeigt danach kein neues Vorhaben; `rb sync --help` Exit 0; `rb neu --bugg x` Exit 2; `rb neu -- --help` legt „--help“ an.
- **Risiken / Abhängigkeiten:** Vor RB-43 und RB-50 umsetzen bzw. deren Optionen hier eintragen. Im Cockpit laufen `:`-Befehle über dieselbe `RBMain.run` (gewollt).

### RB-49 · `rb hilfe` nennt alle Befehle und Optionen in Alltagssprache
- **Priorität:** P2
- **Bereich:** CLI
- **Problem:** Der Hilfetext (`Sources/rb/RBMain.swift:389-437`) nennt `-p <Projekt>` nicht, obwohl Fehlermeldungen darauf verweisen; es fehlen `--mit`, `--entwickelt-mit`, `rb start`, `rb projekt entfernen`, `rb antriebe setzen …`, `rb --version`. `rb hilfe | grep -- "-p\b\|--mit\|--projekt\|remove\|version"` liefert nichts. Untertitel englisch („Multi-Machine Git-Sync“), sync/park mit `refs/relaybox/*` erklärt, `fertig` heißt „als erledigt markieren“ (sonst „Fertig“).
- **Ziel:** Neuer Hilfetext (Spaltenbreite wie bisher, Abschnitt ARCHIV unverändert):
  ```text
  Relaybox (rb <Version>)  ·  Git-Stand über mehrere Rechner · Projekt-Backlog · KI-Terminals

  EINSTIEG
    rb                             Cockpit mit zwei Spalten (Projekte & Backlog); ? zeigt dort alle Tasten
    rb <Projekt>                   Cockpit direkt in einem Projekt öffnen
    rb -p <Projekt> <Befehl>       Befehl für ein Projekt ausführen (sonst gilt der aktuelle Ordner)
    rb <Befehl> --help             Kurzhilfe zu einem Befehl

  STAND ZWISCHEN RECHNERN (ohne Rechner-Kopplung)
    rb sync [Projekt]              Neuesten Stand holen (auch gesicherte Arbeit desselben Branches)
    rb park [Projekt]              Offene Arbeit für die anderen Rechner sichern
    rb status                      Alle Projekte: Branch, geänderte Dateien, offene Vorhaben

  PROJEKT-BACKLOG
    rb ideen [--alle]              Offene Vorhaben des Projekts (--alle: alle Projekte und Eingang)
    rb neu "Titel" [-d "Text"]     Neue Idee anlegen (Bug: rb bug "Titel")
    rb show <V-Nr>                 Beschreibung, Kriterien, Anhänge & Prüfergebnis anzeigen
    rb fertig <V-Nr>               Vorhaben als Fertig markieren
    rb zuordnen <V-Nr> <Projekt>   Idee aus dem Eingang einem Projekt geben

  KI-ARBEIT & QUALITÄT
    rb start [V-Nr|"Auftrag"]      KI auswählen und im Projektordner starten
    rb claude|codex|agy|copilot [V-Nr|"Auftrag"]
                                   Diese KI direkt starten (danach zurück in rb)
    rb vorschlagen                 KI schlägt Ideen fürs Backlog vor
    rb ausarbeiten <V-Nr>          Idee ausarbeiten, ggf. in Feature + Vorhaben teilen
    rb pruefen [V-Nr] [--auto]     Zweit-KI eines anderen Herstellers prüft die Änderungen
                                   (--auto: bei bestandener Prüfung gleich als Fertig markieren)
    rb design <V-Nr>               UI-Entwurf erstellen (nur codex oder agy)
    rb bild "Beschreibung"         Bild/Asset erstellen (nur codex oder agy)
    rb release [Version]           Neue Fassung veröffentlichen (die KI übernimmt den Ablauf)

  EINRICHTUNG
    rb projekt add [Pfad]          Git-Projekt in Relaybox aufnehmen
    rb projekt entfernen <Projekt> Projekt aus Relaybox nehmen (Ordner und Backlog bleiben)
    rb pool                        Pool-Ordner anzeigen
    rb pool setzen <Pfad>          Diesen Rechner mit einem Pool verbinden
    rb pool umziehen <Zielpfad>    Pool in einen neuen Sync-Ordner umziehen
    rb pool importieren <Pfad>     Älteren roam/Signalbox-Pool einmalig übernehmen
    rb antriebe                    KI-Rollen & Regeln anzeigen
    rb antriebe setzen <Rolle> <KI>  Rolle: bauen|planen|pruefen|design · KI: claude|codex|agy|copilot
    rb antriebe setzen auto-merge an|aus
    rb install                     rb nach ~/.local/bin bringen

  OPTIONEN
    -p, --projekt <Name>           Projekt wählen, statt des Ordners, in dem du stehst
    --mit <KI>                     KI für diesen Aufruf (vorschlagen, ausarbeiten, pruefen, design,
                                   bild, release; design und bild: nur codex|agy)
    --entwickelt-mit <KI>          Nur rb pruefen: womit gebaut wurde, falls Relaybox es nicht weiß
    rb --version                   Fassung anzeigen
  ```
- **Umsetzung:**
  1. `printHelp()` durch den Zieltext ersetzen (ARCHIV-Abschnitt zwischen EINRICHTUNG und OPTIONEN belassen).
  2. Zeilen nur aufnehmen, wenn die Funktion existiert: „rb <Befehl> --help“ (RB-48); nach RB-50 lauten die Zeilen `rb sync [Projekt|--alle]` / `rb park [Projekt|--alle]`; nach RB-59 kommt `rb pool projekte <Ordner>       Ordner, in dem die Projekte auf diesem Rechner liegen` dazu.
  3. `README.md`, Befehlsblock (ca. Z. 37-70): fehlende Zeilen ergänzen (`-p`, `rb start`, `rb projekt entfernen`, `rb antriebe setzen`, `rb install`, `rb --version`) und die Zeilen zu sync/park/fertig wortgleich zur Hilfe halten.
- **Tests & Abnahme:** `rb hilfe` enthält „-p, --projekt“, „--mit“, „rb start“, „projekt entfernen“, „antriebe setzen“, „--version“ und weder „refs/relaybox“, „Multi-Machine“ noch „erledigt“; längste Zeile ≤ 100 Zeichen.
- **Risiken / Abhängigkeiten:** `remove` bleibt als Alias gültig (`RBMain.swift:223`). Ändert RB-19 die erlaubten Prüfer, bleibt die Zeile zu `antriebe setzen` gültig (die Ablehnung erklärt sich selbst).

### RB-50 · `rb sync --alle` / `rb park --alle` wirken unabhängig vom aktuellen Ordner
- **Priorität:** P2
- **Bereich:** CLI
- **Problem:** `rb sync`/`rb park` wirken im Projektordner nur auf dieses Projekt, außerhalb auf alle – ohne dass die Ausgabe den Umfang nennt. Belege (im Ordner `rezeptbuch`): `rb sync --alle` → „✗ Projekt „--alle“ nicht gefunden. …“; `rb park -a` → „✗ Projekt „-a“ nicht gefunden.“; `rb sync` → nur „✓ rezeptbuch: Aktuell (main).“ Code: `Sources/rb/RBMain.swift:97-101`, :109-110 (`--alle` nur bei ideen).
- **Ziel:** `rb sync --alle` und `rb park --alle` (kurz `-a`) bearbeiten immer alle Projekte. Wird wegen des aktuellen Ordners nur eines bearbeitet, folgt gedimmt: `• Nur rezeptbuch (aktueller Ordner). Alle Projekte: rb sync --alle` (bzw. `rb park --alle`). `--alle` zusammen mit einem Projektnamen: `✗ Entweder ein Projekt nennen oder --alle.` (Exit 2).
- **Umsetzung:**
  1. `RBMain.swift:97-101`: `let all = sub.contains("--alle") || sub.contains("-a")`; Projektname = erstes Argument ohne führendes `-`; `project: all ? nil : (name ?? active?.name)`. `--alle` hat Vorrang vor einem vom Cockpit vorangestellten `-p` (`TUI.swift:500-505`).
  2. `WorkflowCommands.sync`/`park`: Parameter `scopedByFolder: Bool` (kein Name, kein `--alle`, aber aktives Projekt ohne `-p`) → Hinweiszeile.
  3. Hilfetext: `rb sync [Projekt|--alle]`, `rb park [Projekt|--alle]`.
- **Tests & Abnahme:** Abnahme aus einem Projektordner: `rb sync --alle` listet alle Projekte, Exit 0; `rb sync` zeigt ein Projekt plus Hinweiszeile; `rb sync wetter --alle` Exit 2; im Cockpit holt `:sync --alle` alle.
- **Risiken / Abhängigkeiten:** Die Options-Prüfung aus RB-48 muss `--alle` für sync/park zulassen.

### RB-51 · `rb status` mit Spaltenköpfen, eindeutigen Zellen und „voraus/zurück“
- **Priorität:** P2
- **Bereich:** CLI
- **Problem:** Die Statuszeile hat keine Köpfe; „1 offen“ meint geänderte Dateien, „4 Vorhaben“ offene Vorhaben. Lange Branch-Namen werden samt Klammer abgeschnitten; ob lokale Commits noch nicht auf dem Remote liegen, zeigt der Status nicht, obwohl `GitSync.status` `aheadCount`/`behindCount` liefert (`Sources/RelayboxCore/GitSync.swift:59-79`). Belege: „  wetterstation            [main]               1 offen        4 Vorhaben“; „  rezeptbuch               [feature/einkaufslis sauber         4 Vorhaben“; nach `rb park` steht „sauber“, obwohl der Sicherungs-Commit vor `origin/main` liegt. Code: `Sources/rb/WorkflowCommands.swift:124-145`.
- **Ziel:**
  ```text
    Projekt                  Branch                   Dateien          Stand        Vorhaben
    wetterstation            main                     1 geändert       1 voraus     4 offen
    rezeptbuch               feature/einkaufsliste-…  unverändert      aktuell      4 offen
    vereinsseite             –                        nicht auf diesem Rechner       0 offen
  ```
  Kopfzeile gedimmt; Branch ohne Klammern, Breite 24, Überlänge endet mit „…“ (Projektnamen ebenso); Dateien: „unverändert“ (grün) / „N geändert“ (gelb); Stand: „aktuell“, „N voraus“, „N zurück“, „N voraus, M zurück“ (gelb, wenn ≠ aktuell), „–“ ohne Upstream; Vorhaben: „N offen“. Kopf der Ausgabe: „Rechner: <Name>“, darunter gedimmt „Pool: <Pfad>“ (kein Umbruch bei 80 Spalten).
- **Umsetzung:**
  1. `Sources/rb/TerminalUI.swift`: `UI.fit(_:to:)` (kürzt auf `width-1` + „…“, nur für Strings ohne ANSI).
  2. Zellen-Bildung als reine Funktion (z. B. `StatusRow` im Kern) aus `dirtyCount`, `aheadCount`, `behindCount`, `existsLocally`.
  3. `WorkflowCommands.status`: Kopfzeile drucken, Zellen wie im Ziel, Untertitel aufteilen.
- **Tests & Abnahme:** Unit-Tests der Zellen: unverändert/aktuell, 1 geändert, 2 voraus, 1 voraus + 3 zurück, nicht lokal, überlanger Branch. Abnahme: nach `rb park` zeigt `rb status` „1 voraus“; Zeilen ≤ 100 Spalten.
- **Risiken / Abhängigkeiten:** Voraus/zurück bezieht sich auf den letzten `fetch` (kein Netzaufruf im Status). Format ändert sich für Skripte. Wortwahl „geändert“ gilt auch für RB-82 und RB-103.

### RB-52 · Park-Meldung bildet den Singular („1 Datei“)
- **Priorität:** P3
- **Bereich:** Kern
- **Problem:** `rb park wetterstation` mit einer neuen Datei → „✓ wetterstation: Stand gesichert (1 Dateien) → main auf <Rechner>“ (`Sources/RelayboxCore/GitSync.swift:165`).
- **Ziel:** „(1 Datei)“; ab 2 „(2 Dateien)“; ohne Änderungen unverändert „(aktueller Commit)“.
- **Umsetzung:**
  1. `GitSync.swift:165`: `dirty == 1 ? "1 Datei" : "\(dirty) Dateien"`.
- **Tests & Abnahme:** `PoolAndSyncTests`, `testParkAndSyncOnlyFastForwardSameBranch`: Meldung für genau eine geänderte Datei auf „(1 Datei)“ prüfen.
- **Risiken / Abhängigkeiten:** Keine; die App wertet diesen Text nicht aus.

### RB-53 · `rb antriebe`: Übersicht mit Rollenwörtern; nach dem Setzen wird sie gezeigt
- **Priorität:** P3
- **Bereich:** CLI
- **Problem:** Nach `rb antriebe setzen bauen codex` kommt nur „✓ Antriebe gespeichert.“ – was jetzt gilt, zeigt erst ein zweiter Aufruf. Die Übersicht (`Sources/rb/WorkflowCommands.swift`, `drivesCommand`, ca. :602-609) ist uneinheitlich: „Entwickeln             ChatGPT (Codex) (codex)“ (doppelte Klammer), Prüf-Zeile ohne Kürzel, „Planen / Split“, „Auto-Merge bei Grün“; die Zeilennamen passen nicht zu den Rollenwörtern des Befehls (bauen, planen, pruefen, design).
- **Ziel:** Nach erfolgreichem Setzen: `✓ Gespeichert.` (ggf. gefolgt von den `!`-Zeilen aus RB-21) und direkt darunter die Übersicht:
  ```text
    bauen        ChatGPT (Codex) [codex]         Standard-KI zum Entwickeln
    planen       Claude Code [claude]            Planen & Aufteilen
    pruefen      Antigravity (Gemini) [agy]      Zweit-KI, immer anderer Hersteller als „bauen“
    design       ChatGPT (Codex) [codex]         Design & Bilder, nur codex oder agy
    auto-merge   aus                             Nach bestandener Prüfung automatisch als Fertig markieren
  ```
  (Erklärtexte gedimmt; KI-Namen aus `label`, Kürzel aus `cliSlug`; Prüf-Zeile zeigt den wirksamen Prüfer.)
- **Umsetzung:**
  1. Übersicht in `printDrives(org)` ziehen und auf das Zielformat umstellen.
  2. Nach dem Speichern `UI.ok("Gespeichert.")` + `printDrives(org)`; die Hinweiszeilen „Ändern: …“ bleiben am Ende.
- **Tests & Abnahme:** Abnahme: `rb antriebe setzen planen agy` zeigt „✓ Gespeichert.“ und die Tabelle; keine Folge „(Codex) (codex)“ mehr in der Ausgabe.
- **Risiken / Abhängigkeiten:** Nach RB-45 und RB-21 umsetzen (gleiche Funktion; „✓ Antriebe gespeichert.“ wird hier zu „✓ Gespeichert.“). Die Erklärtexte der rechten Spalte sind dieselben wie die Beschriftungen in den Einstellungen der App (RB-130); RB-118 fügt die Zeile `pruef-befehle` hinzu.

### RB-54 · `rb pruefen` sagt, dass geprüft wird, und nennt ohne V-Nr ein Ergebnis
- **Priorität:** P2
- **Bereich:** CLI
- **Problem:** Nach der Kopfzeile kommt minutenlang nichts (die Ausgabe der Prüf-KI wird erst am Ende gedruckt; `Sources/rb/WorkflowCommands.swift:493-511`). Ohne Vorhaben (`rb pruefen`) endet der Befehl nach dem Text der KI ohne eigene Ergebniszeile (`if let item = targetItem`, :520); nur der Exit-Code trägt das Urteil.
- **Ziel:** Direkt nach der Kopfzeile: `• <KI-Name> prüft jetzt die letzten Änderungen. Das kann einige Minuten dauern – der Bericht erscheint am Ende. Abbrechen: Ctrl-C`. Ohne V-Nr am Ende: `✓ Prüfung bestanden (<ki>). Nichts im Backlog vermerkt – mit V-Nr aufrufen, um das Ergebnis am Vorhaben festzuhalten.` bzw. `✗ Prüfung: zurückgegeben (<ki>). Nichts im Backlog vermerkt – mit V-Nr aufrufen, um das Ergebnis am Vorhaben festzuhalten.`
- **Umsetzung:**
  1. `reviewAndMerge`: nach `UI.header` (:493) die Info-Zeile und `Console.flush()`.
  2. Nach dem `if let item = targetItem { … }`-Block ein `else`-Zweig mit den Ergebniszeilen (nur bei sauberem Lauf; sonst steht die Fehlermeldung).
- **Tests & Abnahme:** Attrappen-`codex` (wartet 3 s, druckt „ERGEBNIS: OK passt“), Aufruf mit `--entwickelt-mit claude --mit codex`: Hinweis erscheint sofort, Bericht nach 3 s; ohne V-Nr ✓-Zeile, Exit 0; Variante „ERGEBNIS: ZURUECK x“ → ✗-Zeile, Exit 1. Einmal Ctrl-C während des Wartens: `rb` und Attrappe enden.
- **Risiken / Abhängigkeiten:** Nach RB-1 umsetzen (gleiche Funktion).

### RB-55 · Mehrdeutige V-Nr: je Treffer der Zusatz, der sie eindeutig macht
- **Priorität:** P2
- **Bereich:** CLI
- **Problem:** Außerhalb eines Projektordners passt `V-1` auf mehrere Projekte und den Eingang. Beleg `rb show V-1`: „✗ „V-1“ ist nicht eindeutig – es passen 3 Vorhaben:“, drei Zeilen mit „(id 1FE18929)“ usw., dann „• Projekt mit -p <Projekt> angeben.“ – für den Eingang gibt es kein `-p`; die Trefferliste läuft über stdout, die Kopfzeile über stderr (`Sources/rb/WorkflowCommands.swift:60-75`).
- **Ziel:** (alles auf stderr; Projekte zuerst, Eingang zuletzt)
  ```text
    ✗ „V-1“ gibt es mehrfach:
      V-1  wetterstation   Regenmenge pro Stunde anzeigen       -p wetterstation
      V-1  rezeptbuch      Einkaufsliste aus Rezepten           -p rezeptbuch
      V-1  Eingang         Idee unterwegs: Backup der Fotos     id 1FE18929
    • Eindeutig wird es mit dem Projekt (rb -p wetterstation show V-1) oder mit der id (rb show 1FE18929).
  ```
  Liegen alle Treffer im selben Projekt, bleibt der bisherige id-Hinweis.
- **Umsetzung:**
  1. `resolveItem` erhält `command: String` (der getippte Befehl); Aufrufer (ca. Z. 211, 240, 257, 312, 446, 474, 555) anpassen.
  2. Trefferzeilen über `Console.writeError`; rechte Spalte `-p <Name>` bzw. `id <8 Zeichen>` (gedimmt).
  3. Schlusszeile mit dem ersten Projekt-Treffer und der id des Eingang-Treffers (ohne Eingang-Treffer: id des ersten Treffers).
- **Tests & Abnahme:** Abnahme im Test-Pool: `rb show V-1 2>/dev/null` gibt nichts aus; die beiden vorgeschlagenen Befehle laufen unverändert kopiert mit Exit 0.
- **Risiken / Abhängigkeiten:** `lookupItem` akzeptiert id-Präfixe erst ab 8 Zeichen (`TaskPool.swift:328`) – genau 8 zeigen.

### RB-56 · `rb ideen` über alle Projekte: „in Arbeit“ kennzeichnen, Leerzustand, Eingang zuletzt
- **Priorität:** P3
- **Bereich:** CLI
- **Problem:** Die projektübergreifende Liste mischt Ideen und laufende Vorhaben ohne Kennzeichen (`Sources/rb/WorkflowCommands.swift:150-161`), die Projektansicht hat dagegen „Bauen“/„Ideen“ (:166-174). Beleg: unter „wetterstation (5)“ steht „V-1     Regenmenge pro Stunde anzeigen [✗ claude]“ zwischen den Ideen. Leerer Pool: nur „Backlog · Alle Projekte  ·  0 offen“.
- **Ziel:** Vorhaben der Stufe Bauen stehen je Projekt zuerst und tragen gedimmt „ · in Arbeit“: `  V-1     Regenmenge pro Stunde anzeigen · in Arbeit [✗ claude]`. Leerzustand (gedimmt): `  Nichts offen. Neue Idee: rb neu "Titel"  (im Projektordner oder mit -p <Projekt>, sonst landet sie im Eingang)`. Gruppen: Projekte alphabetisch, „Eingang“ zuletzt mit Zusatz `Eingang (1) · zuordnen mit rb zuordnen <V-Nr> <Projekt>`.
- **Umsetzung:**
  1. `printRow(_:showStage:)` (:179-190): Parameter, der bei `stage == .build` „ · in Arbeit“ anhängt.
  2. `listIdeas` (:150-161): je Gruppe Bauen zuerst; Schlüssel sortieren, „Eingang“ ans Ende; Leerzustand; Gruppenzeile des Eingangs mit Zusatz.
- **Tests & Abnahme:** Abnahme: ein Vorhaben auf Stufe build → `rb ideen` führt es zuerst mit „· in Arbeit“; leerer Pool → Leerzustandszeile; Eingang steht unten.
- **Risiken / Abhängigkeiten:** Keine.

### RB-57 · Farbe je Ausgabestrom; `TERM=dumb` und `NO_COLOR` nach Konvention
- **Priorität:** P3
- **Bereich:** CLI
- **Problem:** Ob gefärbt wird, entscheidet allein `isatty(STDOUT)` (`Sources/rb/TerminalUI.swift:13-16`); `UI.err` (:70) färbt damit stderr auch, wenn es in eine Datei geht. Belege (pty): stdout = pty, stderr → Datei, `rb show V-99`: Datei enthält `\x1b[31m✗\x1b[0m …`; `TERM=dumb rb status` → `\x1b[1m\x1b[36mRelaybox Status…`; `NO_COLOR=` (leer) schaltet Farbe ab, entgegen der Konvention.
- **Ziel:** stdout-Texte nur farbig, wenn stdout ein Terminal ist; `UI.err` nur, wenn stderr eines ist. Keine Farbe, wenn `NO_COLOR` gesetzt und nicht leer ist oder `TERM` gleich `dumb` ist. Sichtbare Texte unverändert.
- **Umsetzung:**
  1. Reine Funktion im Kern (`Sources/RelayboxCore/TerminalKeys.swift`): `public enum TerminalColor { public static func allowed(environment: [String: String]) -> Bool }` (NO_COLOR nicht leer → false; TERM == "dumb" → false).
  2. `TerminalUI.swift`: `useColorOut = allowed && isatty(STDOUT_FILENO) != 0`, `useColorErr = allowed && isatty(STDERR_FILENO) != 0`; `ansi(_:_:)` bekommt `enabled: Bool = useColorOut`; `err` nutzt `useColorErr`.
- **Tests & Abnahme:** Unit-Test: NO_COLOR="1" → aus; NO_COLOR="" → an; TERM=dumb → aus. pty-Abnahme: stderr-Datei ohne `\x1b`; `TERM=dumb rb status` ohne `\x1b`.
- **Risiken / Abhängigkeiten:** Das Cockpit hat eine eigene Palette – RB-67 nutzt dieselbe Kern-Funktion.

### RB-58 · `rb <Projekt> <Befehl>` nennt den richtigen Aufruf
- **Priorität:** P3
- **Bereich:** CLI
- **Problem:** Weil `rb <Projekt>` das Cockpit öffnet, liegt `rb wetter ideen` nahe. Beleg: `rb WETTER ideen` → „✗ Unbekannter Befehl „rb wetter“. `rb hilfe` zeigt alle Möglichkeiten.“ (kleingeschrieben statt wie getippt; `Sources/rb/RBMain.swift:83, 87, 193-195`).
- **Ziel:** Passt das erste Wort auf genau ein Projekt, folgen weitere Wörter und ist kein `-p` gesetzt: `✗ „rb WETTER ideen“ gibt es so nicht. Meintest du: rb -p wetterstation ideen` (Exit 2). Sonst wie bisher, aber in getippter Schreibweise: `✗ Unbekannter Befehl „rb Frobnicate“. …`.
- **Umsetzung:**
  1. `RBMain.swift`, `default:`-Zweig: `let hits = ctx.matchProjects(rest[0])`; bei `hits.count == 1 && !sub.isEmpty && explicitProject == nil` die „Meintest du“-Meldung mit `hits[0].name` und `sub.joined(separator: " ")`.
  2. In beiden Meldungen `rest[0]` statt `cmd`.
- **Tests & Abnahme:** Abnahme: `rb WETTER ideen` → Zieltext, der vorgeschlagene Befehl läuft kopiert mit Exit 0; `rb Frobnicate` zeigt die getippte Schreibweise; `rb wetter` allein öffnet weiter das Cockpit.
- **Risiken / Abhängigkeiten:** Nur ein Hinweis, keine stille Umdeutung.

### RB-59 · Projekte-Ordner per `rb` einstellbar und sichtbar
- **Priorität:** P2
- **Bereich:** CLI
- **Problem:** `rb pool setzen <Pfad>` schreibt immer `PROJECTS="<Home>/Developer"`; `PoolMigration.setPool` hat den Parameter `projectsDir`, die CLI reicht ihn nie durch (`Sources/rb/RBMain.swift:240-249`), `rb pool` zeigt den Ordner nicht. Unter Linux liegen Projekte meist anderswo; Projekte ohne eigenen Pfad (auf einem anderen Rechner unter `<Projekte-Ordner>/<Name>` aufgenommen) erscheinen dann als „nicht lokal“ und `rb sync` klont sie nach `~/Developer/<Name>`. Heute nur über die Konfigurationsdatei oder `RELAYBOX_PROJECTS` änderbar – beides undokumentiert.
- **Ziel:** `rb pool setzen <Pfad> [--projekte <Ordner>]` setzt beides; `rb pool projekte <Ordner>` ändert nur den Projekte-Ordner. `rb pool` zeigt „Aktueller Pool       <Pfad>“ und „Projekte-Ordner      <Pfad>“ sowie unten gedimmt „Projekte:  rb pool projekte ~/code“. Erfolg: „Projekte-Ordner gesetzt auf: <Pfad> (hier sucht und klont rb deine Projekte)“. Fehlt der Ordner: „Den Ordner <Pfad> gibt es nicht.“ (Exit 1, nichts geändert – gilt auch für `--projekte`).
- **Umsetzung:**
  1. `RBMain.poolCommand`, `setzen`: Wert von `--projekte` (über `flagValue`) prüfen (existiert, ist Verzeichnis) und als `projectsDir:` an `PoolMigration.setPool` geben; Pfad-Positional über `stripFlags`.
  2. Neuer Zweig `projekte`/`projects`: Konfiguration laden (ohne: „Noch kein Pool eingerichtet.“), Ordner prüfen, `cfg.projectsDir = expandTilde(…)`, `cfg.save()`.
  3. Übersicht von `rb pool` um Zeile und Beispielbefehl ergänzen; `printHelp()` und README-Befehlsliste um `rb pool projekte <Ordner>       Ordner, in dem die Projekte auf diesem Rechner liegen`.
- **Tests & Abnahme:** Mit `RELAYBOX_CONFIG` (RB-29): `PoolAndSyncTests` – speichern mit `projectsDir`, laden, Wert stimmt, POOL bleibt. Abnahme (Docker oder Temp-Konfiguration): `rb pool setzen ~/pool --projekte ~/code && rb pool` zeigt beide Zeilen; `rb pool projekte /gibtsnicht` → Fehlertext, Exit 1, Datei unverändert.
- **Risiken / Abhängigkeiten:** Projekte mit relativem Pfad werden danach im neuen Ordner gesucht (die Erfolgsmeldung sagt das). Die Mac-App hat dieselbe Lücke – dafür gibt es RB-129. Braucht RB-29 für den Test.

### RB-60 · `rb install` kopiert unter Linux und prüft den Suchpfad
- **Priorität:** P3
- **Bereich:** CLI
- **Problem:** `scripts/install-linux.sh` kopiert `rb` nach `~/.local/bin/rb`; `rb install` legt dagegen einen Symlink auf das laufende Binary an und löscht dafür eine vorhandene Datei (`Sources/rb/RBMain.swift:303-323`). Beleg (Docker): nach dem Skript `.build/release/rb install` → „✓ Befehl `rb` eingerichtet: /root/.local/bin/rb → /work/.build/aarch64-unknown-linux-gnu/release/rb“ – nach `rm -rf .build` ist `rb` weg; kein PATH-Hinweis, obwohl `~/.local/bin` nicht im PATH war. Unter macOS zeigt der Link bewusst ins App-Bundle.
- **Ziel:** Unter Linux kopiert `rb install`: „✓ Befehl `rb` installiert: <Ziel> (Kopie von <Quelle>)“; ist das Ziel schon dieselbe Datei: „✓ Befehl `rb` ist schon eingerichtet: <Ziel>“. Auf beiden Systemen folgt, wenn `~/.local/bin` nicht in PATH steht: „! <Ordner> ist noch nicht im Suchpfad (PATH) – `rb` wird so nicht gefunden.“ und „  Für dieses Terminal: export PATH="$HOME/.local/bin:$PATH"“. Hilfezeile: „rb install                     rb nach ~/.local/bin bringen (macOS: Verknüpfung, Linux: Kopie)“.
- **Umsetzung:**
  1. `RBMain.installSymlink`: `#if os(Linux)`-Zweig – `exe == target.path` → „schon eingerichtet“; sonst in Nachbardatei `rb.neu` kopieren, 0755, per rename atomar ersetzen (ein laufendes `rb` nie überschreiben).
  2. Reine Funktion im Kern `PathCheck.contains(dir:in:)` (abschließenden Slash tolerieren); gemeinsam für beide Systeme die zwei Hinweiszeilen.
  3. Hilfetext anpassen.
- **Tests & Abnahme:** `TerminalKeyTests` o. ä.: `PathCheck.contains` mit/ohne Eintrag, mit Slash. Abnahme in Docker: nach dem Skript `.build/release/rb install` → `test ! -L ~/.local/bin/rb`; `rm -rf .build && ~/.local/bin/rb --version` läuft; PATH-Hinweis erscheint.
- **Risiken / Abhängigkeiten:** macOS-Verhalten (Symlink, von der App genutzt) bleibt; ein Quellcode-Build unter macOS verlinkt weiter nach `.build` (bewusst unverändert).

### RB-61 · Einrichtungshinweise nennen den erkannten Sync-Ordner und unter Linux keine Mac-App
- **Priorität:** P3
- **Bereich:** CLI
- **Problem:** Ohne Konfiguration zeigt `rb` auch unter Linux „• Oder öffne einmal Relaybox.app.“; als Beispiel steht immer `~/kDrive/Relaybox-Pool` (`Sources/rb/RBMain.swift:51-52, 296-297`; `scripts/install-linux.sh:19, 29`), auch wenn z. B. `~/Nextcloud` erkannt wurde. Wer den Befehl übernimmt, legt den Pool in einen neuen, nicht synchronisierten Ordner (`setPool` legt den Pfad an, `PoolMigration.swift:91`).
- **Ziel:** Beispielpfad = `<erster erkannter Sync-Ordner>/Relaybox-Pool` in `~/…`-Schreibweise, in doppelten Anführungszeichen, wenn er Leerzeichen enthält (z. B. `rb pool setzen "~/Library/Mobile Documents/com~apple~CloudDocs/Relaybox-Pool"`). Ist keiner erkannt: „rb pool setzen <dein Sync-Ordner>/Relaybox-Pool“ und davor „• Kein Sync-Ordner erkannt – nimm einen Ordner, den dein Sync-Dienst (kDrive, Nextcloud, Syncthing, Dropbox …) auf allen Rechnern abgleicht.“ Die Zeile „Oder öffne einmal Relaybox.app.“ nur unter macOS. `install-linux.sh` endet mit „  Einrichten: rb pool   (zeigt erkannte Sync-Ordner und den passenden Befehl)“ (beide Stellen).
- **Umsetzung:**
  1. Kern (`PoolMigration.swift`, neben `detectSyncFolders(home:)`): `public static func examplePoolPath(detected: [...], home: String) -> String` (Fallback-Text, `~`-Schreibweise, Anführungszeichen bei Leerzeichen).
  2. `RBMain.swift`: Erststart-Block (Z. 40-55) und `poolCommand`-Übersicht (296-297) darauf umstellen; Relaybox.app-Zeile in `#if os(macOS)`.
  3. `scripts/install-linux.sh` Z. 19 und 29 ändern.
- **Tests & Abnahme:** `PoolAndSyncTests`: Temp-Home mit `Nextcloud/` → „~/Nextcloud/Relaybox-Pool“; Ordner mit Leerzeichen → in Anführungszeichen; leeres Home → Fallback. Abnahme in Docker: `mkdir ~/Nextcloud; rb` zeigt den Nextcloud-Befehl, keine Zeile mit „Relaybox.app“.
- **Risiken / Abhängigkeiten:** `expandTilde` löst die Tilde auch in Anführungszeichen auf. RB-110 ändert dieselben Skriptzeilen.

### RB-62 · Cockpit `g` unter Linux: fehlendes Zwischenablage-Werkzeug wird benannt
- **Priorität:** P3
- **Bereich:** TUI
- **Problem:** Unter Linux liest `rb` die Zwischenablage über `wl-paste` oder `xclip` (`Sources/rb/TerminalUI.swift:95, 117-120, 133-149`). Ist keines installiert (häufig, über SSH immer), erscheint dieselbe Meldung wie bei leerer Zwischenablage: „Kein Bild/Screenshot in der Zwischenablage gefunden.“ (Beleg: Docker, Cockpit per pty: Tab, ↓, `o`, `g`).
- **Ziel:** Fehlen beide Werkzeuge: „Für Bilder aus der Zwischenablage fehlt wl-paste (wl-clipboard) oder xclip.“ (75 Zeichen). Sind sie da, aber kein Bild liegt vor: unverändert.
- **Umsetzung:**
  1. `TerminalUI.swift`, `ClipError`: neuer Fall `toolMissing` mit dem Text.
  2. `readLinuxClipboardPNG` liefert drei Zustände (Bild / kein Bild / kein Werkzeug): liefert `AIRunner.findBinary` für beide nil → `toolMissing`.
  3. `saveScreenshot` reicht den Fall durch (`#if !os(macOS)`).
- **Tests & Abnahme:** pty-Abnahme in Docker: ohne Werkzeuge der neue Text; nach `apt-get install -y xclip` (ohne X-Server) der alte. macOS-Build grün.
- **Risiken / Abhängigkeiten:** Keine.

### RB-63 · Cockpit: Statusmeldung gilt bis zum nächsten Tastendruck und zeigt ihre Art
- **Priorität:** P2
- **Bereich:** TUI
- **Problem:** `statusMessage` wird nur überschrieben, nie geleert (`Sources/rb/TUI.swift:768-773`, Setzen u. a. :250, :263, :280, :317, :328, :330, :439). Nach der ersten Meldung (z. B. `r` → „Aktualisiert.“) ist die Tastenleiste für den Rest der Sitzung weg. Meldungen veralten: nach einem Projektwechsel steht weiter „2 markiert ([x] Löschen · [f] Fertig · [Esc] Aufheben)“, obwohl die Markierungen still entfernt wurden. Fehler erscheinen im selben Grün wie Erfolg.
- **Ziel:** Der nächste Tastendruck löscht die Meldung (und wird normal ausgeführt); danach steht wieder die Tastenleiste. Solange Vorhaben markiert sind, zeigt die Zeile dauerhaft (aus dem Zustand berechnet): „<n> markiert · [x] Löschen · [f] Fertig · [Esc] Aufheben“. Erfolg grün mit „✓ “, Hinweis gelb mit „! “, Fehler rot mit „✗ “. Entfernt ein Projektwechsel Markierungen: einmalig „! Markierung aufgehoben (Projekt gewechselt).“
- **Umsetzung:**
  1. `statusMessage: String` ersetzen durch `private var status: (kind: StatusKind, text: String)?` (`enum StatusKind { case ok, hint, error }`) und `say(_ kind:, _ text:)`.
  2. Hauptschleife (:204-207): nach `readKey()` für echte Tasten (nicht `.resize`, nicht nil) zuerst `status = nil`.
  3. Alle Zuweisungen umstellen: ok = angelegt/gespeichert/Fertig/gelöscht/Aktualisiert/Zurück aus …/Screenshot angehängt; hint = „Markierung aufgehoben.“, „Erst …“, „Nichts gelöscht.“; error = „Keine KI-CLI gefunden.“, „Kein Projekt gewählt.“, „Titel darf nicht leer sein.“, Fehlertext aus `ClipboardAttachment` (:398).
  4. Render (:768-773): Reihenfolge Filter-/Befehlseingabe > `status` > Markier-Zeile > Tastenleiste; Farbe und Präfix nach `kind`. Sonderfall :250 entfernen.
  5. `reloadItems()` (:568-574): **vor** dem Setzen von `itemsProject` (erste Zeile) merken, ob Markierungen vorhanden waren und das Projekt wechselt → Hinweis.
- **Tests & Abnahme:** pty: (a) `r` → „✓ Aktualisiert.“, danach `j` → Tastenleiste wieder sichtbar; (b) `Tab j Space Space` → Markier-Zeile bleibt nach `j`; `Esc` → „! Markierung aufgehoben.“; (c) eine Fehlermeldung (z. B. leerer Titel im Formular) erscheint rot (`38;2;248;113;113` im Rohstrom).
- **Risiken / Abhängigkeiten:** Berührt viele Stellen; vor den Karten umsetzen, die neue Meldungen einführen (RB-65, RB-75, RB-80), und die Texte aus RB-15, RB-16, RB-14 in `say` überführen.

### RB-64 · Cockpit: Tastenleiste passt sich Breite und Spalte an; Hilfe und Ende immer sichtbar
- **Priorität:** P2
- **Bereich:** TUI
- **Problem:** Die Tastenleiste ist eine feste Zeichenkette (141 Zeichen, `Sources/rb/TUI.swift:771-772`) und wird hart gekappt. Bei 80×24 endet sie mit „… [Space] Mark.  [p]“, bei 100×30 mit „… [p] Prüfen  [R] Release“ – „[?] Hilfe“ und „[q] Ende“ sind in üblichen Fenstern nie sichtbar; `/`, `:`, `f`, `x` stehen gar nicht drin; die Leiste ist in beiden Spalten gleich.
- **Ziel:** „[?] Hilfe  [q] Ende“ steht immer rechtsbündig; links werden Einträge in fester Reihenfolge nur ganz oder gar nicht gezeigt.
  Projektspalte: „[↑↓] Wählen“, „[Tab] Vorhaben“, „[Enter] KI starten“, „[n] Neu“, „[s] Holen“, „[u] Sichern“, „[/] Filter“, „[v] Vorschläge“, „[R] Release“.
  Vorhaben-Spalte: „[↑↓] Wählen“, „[Tab] Projekte“, „[o] Details“, „[n] Neu“, „[f] Fertig“, „[Enter] KI starten“, „[Leer] Markieren“, „[p] Prüfen“, „[x] Löschen“, „[/] Filter“, „[a] Ausarbeiten“, „[d] Design“.
  Beispiel 80 Spalten, Vorhaben-Spalte: ` [↑↓] Wählen  [Tab] Projekte  [o] Details  [n] Neu  [f] Fertig` + Leerraum + `[?] Hilfe  [q] Ende`.
- **Umsetzung:**
  1. Kern (`Sources/RelayboxCore/TerminalKeys.swift`): `public enum KeyBar { public static func fit(left: [String], right: [String], width: Int) -> String }` – `right` (zwei Leerzeichen getrennt) rechtsbündig, links so viele Einträge wie mit mindestens 2 Spalten Abstand passen; Ergebnis genau `width` Zeichen (bei zu kleiner Breite `right` gekürzt).
  2. `TUI.swift:770-773`: `KeyBar.fit(left: activePane == .projects ? projectKeys : itemKeys, right: ["[?] Hilfe", "[q] Ende"], width: cols)`; Listen als `private static let`.
- **Tests & Abnahme:** `TerminalKeyTests`: `KeyBar.fit` bei width 80/100/200/30 – Länge == width, endet auf „[q] Ende“, keine angeschnittenen Einträge, bei 200 alle Einträge. pty 80×24 und 100×30: letzte Zeile endet mit „[?] Hilfe  [q] Ende“.
- **Risiken / Abhängigkeiten:** Gleiche Render-Stelle wie RB-63 (danach umsetzen). „Holen/Sichern“ passt zu RB-74.

### RB-65 · Cockpit: Esc beendet nie; längere Wartezeit für Escape-Folgen
- **Priorität:** P2
- **Bereich:** TUI
- **Problem:** Esc ist „zurück“ (Filter leeren, Markierung aufheben, Spalte verlassen) und zuletzt „beenden“ (`Sources/rb/TUI.swift:217-221`, `else { return 0 }`). Der Rest einer Escape-Folge muss binnen 25 ms eintreffen (:939, :943), sonst zählt das erste Byte als Esc – über langsame Verbindungen kann eine Pfeiltaste das Cockpit beenden. Beleg (pty): ein einzelnes Byte 0x1B in der Projektspalte → Prozess beendet.
- **Ziel:** Esc beendet nie. Ist nichts mehr zurückzunehmen: Statuszeile „Beenden mit [q].“ Beenden nur mit `q`, `:q`, Strg-C. Wartezeit für den Rest einer Escape-Folge: 100 ms.
- **Umsetzung:**
  1. `TUI.swift:221`: `else { statusMessage = "Beenden mit [q]." }` (bzw. Hinweis über `say` nach RB-63).
  2. :939 (und :943): `readByte(timeoutMs: 100)`.
  3. Doc-Kommentar `Sources/RelayboxCore/TerminalKeys.swift:8-11` („Escape (which would quit …)“) anpassen.
- **Tests & Abnahme:** pty: (a) 0x1B in der Projektspalte → Prozess lebt, „Beenden mit [q].“; (b) 0x1B, 60 ms Pause, „[B“ → Auswahl eine Zeile tiefer; (c) `q` beendet mit Exit 0 und stellt das Terminal wieder her.
- **Risiken / Abhängigkeiten:** 100 ms Verzögerung für ein echtes Esc ist spürbar, aber unkritisch.

### RB-66 · Cockpit: aktiver Filter bleibt sichtbar; Esc im Filterfeld bricht ab; „Keine Treffer“
- **Priorität:** P2
- **Bereich:** TUI
- **Problem:** Nach `/regen` + Enter verschwindet die Eingabezeile, der Filter bleibt aktiv: „▾ IDEEN (1)“ statt 3, nirgends steht, dass gefiltert wird (`Sources/rb/TUI.swift:764-765`, Kopfzeile :715). Esc im Filterfeld übernimmt die Eingabe wie Enter (:482-488). Ohne Treffer (`/zzz`) ist die Spalte leer. Nach dem Filtern steht die Auswahl auf der Gruppenzeile.
- **Ziel:** (1) Kopfzeile der gefilterten Spalte zeigt den Filter: „› BACKLOG · wetterstation · Filter „regen“ (1 von 4)“ bzw. „› PROJEKTE (3) · Filter „wet““ – nur, wenn es in die Spaltenbreite passt (sonst Filtertext mit „…“ kürzen, notfalls Zusatz weglassen). (2) Im Filterfeld: Enter übernimmt, Esc stellt den Filter von vor dem `/` wieder her; Eingabezeile „ /regen_   [Enter] übernehmen · [Esc] abbrechen“. (3) Ohne Treffer: „  Keine Treffer für „zzz“. [Esc] hebt den Filter auf.“ (4) Beim Tippen springt die Auswahl der Vorhaben-Spalte auf das erste passende Vorhaben.
- **Umsetzung:**
  1. `private var filterBeforeEdit = ""`, bei `/` (:283) setzen; `handleInput` `.filter`: `.enter` → übernehmen; `.escape` → `changeFilter { $0 = filterBeforeEdit }`.
  2. Kopfzeilen (:693-694, :715-717): Zusatz „ · Filter „<text>“ (<Treffer> von <gesamt>)“; `fit()` (:964-967) kürzt nicht – den Text vorher selbst auf die Spaltenbreite (`leftW` ist nur 26–34) begrenzen.
  3. Eingabezeile (:765): Hinweis rechts, wenn die Breite reicht.
  4. Listenbereich (:731-732 bzw. :697): Filter aktiv und keine Zeilen → Leertext in `Pal.muted`.
  5. `changeFilter` (:554-558): bei `activePane == .items` `selectedItemRowIdx` auf die erste `.item`-Zeile.
- **Tests & Abnahme:** pty: `Tab / regen Enter` → Kopfzeile enthält „Filter „regen“ (1 von 4)“, Vorschau zeigt V-1 ohne weiteres `j`; `/ zzz` → „Keine Treffer für „zzz“.“; `/ x Esc` nach bestätigtem „regen“ → Filter wieder „regen“; `Esc` → Filter weg; bei 80 Spalten läuft keine Kopfzeile über den Rahmen.
- **Risiken / Abhängigkeiten:** Nach RB-15 (Rücktaste ist im Normalmodus frei).

### RB-67 · Cockpit beachtet `NO_COLOR` und kommt ohne 24-Bit-Farbe aus; Auswahl trägt ein Zeichen
- **Priorität:** P2
- **Bereich:** TUI
- **Problem:** Die Palette `Pal` besteht aus fest verdrahteten 24-Bit-Sequenzen (`Sources/rb/TUI.swift:73-90`). Messung: mit `NO_COLOR=1`, mit `TERM=xterm` ohne `COLORTERM` und mit `TERM=dumb` enthält der erste Bildaufbau jeweils weiter rund 170–210 Truecolor-Sequenzen. In Terminals ohne 24-Bit-Farbe ist dann auch die Auswahl unsichtbar – die gewählte Zeile unterscheidet sich nur durch `selBG` (:698-709, :733-751).
- **Ziel:** Drei Stufen, beim Start bestimmt: „voll“ (heutige Palette), wenn `COLORTERM` `truecolor` oder `24bit` enthält; „einfach“ (16 ANSI-Farben ohne eigenen Hintergrund: Text Standard, gedämpft `ESC[2m`, Akzent `ESC[35m`, Cyan 36, Grün 32, Gelb 33, Rot 31, Leisten und Auswahl `ESC[7m`) für alle anderen; „ohne“ (nur fett `ESC[1m` und invers `ESC[7m`), wenn Farbe laut `NO_COLOR`/`TERM=dumb` nicht erlaubt ist. In allen Stufen trägt die gewählte Zeile „›“ in der ersten Spalte (Projekt: „› ○ wetterstation  3“, Vorhaben: „›  V-1 Regenmenge …“, markiert: „›* V-1 …“).
- **Umsetzung:**
  1. Kern: `public enum TerminalColorMode { case full, basic, none; public static func detect(environment: [String: String]) -> TerminalColorMode }` (nutzt dieselbe „erlaubt“-Regel wie RB-57: `NO_COLOR` nicht leer oder `TERM=dumb` → `.none`).
  2. `TUI.swift`: `Pal` zu `struct Palette` mit Instanzfeldern; `Palette.full/.basic/.plain`; `private let pal` in `RelayboxTUI`, gewählt in `init`. In `.basic`/`.plain` sind `bg`, `barBG`, `pillBG`, `ink` leer, `selBG` = `ESC[7m`.
  3. Alle `Pal.x` → `pal.x`; `ItemRow.header(color:)` und `itemRows()` (:602-606) nehmen Farben aus `pal`.
  4. Auswahlzeichen: in :702/:707/:736/:748 bei `sel` das erste Leerzeichen durch „›“ ersetzen.
  5. `README.md`: ein Satz zu `NO_COLOR` und `COLORTERM`.
- **Tests & Abnahme:** Kern-Test: NO_COLOR=1 → none; COLORTERM=truecolor → full; TERM=xterm-256color ohne COLORTERM → basic; TERM=dumb → none; NO_COLOR="" → ignoriert. pty: mit `NO_COLOR=1` keine Sequenz `ESC[38;`/`ESC[48;`/`ESC[3xm` im Rohstrom; gewählte Zeile beginnt mit „›“.
- **Risiken / Abhängigkeiten:** Vor dem Umsetzen in Terminal.app prüfen, ob `COLORTERM` gesetzt ist (`echo $COLORTERM`); ist es dort leer, obwohl 24-Bit-Farbe funktioniert, zusätzlich `TERM_PROGRAM` bekannter Truecolor-Terminals als „voll“ werten. Über SSH fehlt `COLORTERM` oft → einfache Stufe (im README erwähnen). RB-81 nutzt dasselbe Zeichen.

### RB-68 · Cockpit: Mindestgröße 60 × 12 mit klarer Meldung
- **Priorität:** P2
- **Bereich:** TUI
- **Problem:** `termSize()` liefert bei ≤ 20 Spalten oder ≤ 10 Zeilen stillschweigend 100×30 (`Sources/rb/TUI.swift:950-956`): ein 40×10-Fenster zeigt nur die linke obere Ecke. Bei 40×20 sind die Mindestbreiten der Spalten (26 + 20 + 3, :660-662) größer als das Fenster: rechter Rahmen fehlt, Kopfzeile klebt zusammen. Bei 60×12 bleiben wegen 4 fester Vorschauzeilen (:678-679) nur 3 Listenzeilen.
- **Ziel:** Unter 60 Spalten × 12 Zeilen zeichnet das Cockpit nur zentriert: „Fenster zu klein für Relaybox.“ / „Bitte auf mindestens 60 × 12 vergrößern (jetzt 40 × 10).“; Tasten außer `q`/Strg-C werden ignoriert; nach dem Vergrößern erscheint sofort das normale Bild. Liefert das Terminal keine Größe, gilt 80×24. Bei weniger als 16 Zeilen schrumpft die Vorschau auf 2 Zeilen.
- **Umsetzung:**
  1. `termSize()`: echte Größe, wenn ioctl gelingt und beide Werte > 0; sonst (80, 24).
  2. `render()` (:658): am Anfang `if cols < 60 || rows < 12 { renderTooSmall(cols, rows); return }` (Bildschirm löschen, zwei Zeilen mittig, `needsClear = true`).
  3. Hauptschleife: im Zu-klein-Zustand nur `q`, Strg-C, `.resize`, `.eof` verarbeiten.
  4. :678: `let previewH = rows < 16 ? 2 : 4`.
- **Tests & Abnahme:** pty mit Größenwechsel: 40×10 → genau die Meldung mit „(jetzt 40 × 10)“; 80×24 → vollständiges Bild; 60×12 → 5 Listenzeilen; `j` im Zu-klein-Zustand ändert die Auswahl nicht.
- **Risiken / Abhängigkeiten:** RB-71 nutzt dieselben Grenzen.

### RB-69 · Cockpit rechnet in Bildschirmspalten; Emoji bleiben in Titeln erhalten
- **Priorität:** P3
- **Bereich:** TUI
- **Problem:** `padPlain` (`Sources/rb/TUI.swift:958-962`) zählt Zeichen statt Spalten und wirft alle Zeichen ab U+1F000 weg; `fit` nutzt `plain.count` (:964-967). Belege: Titel „天気予報を日本語で表示する“ → Zeile mit 80 Zeichen, aber 93 Spalten, der rechte Rahmen rutscht aus dem Fenster; „Emoji 🌧️ im Titel anzeigen“ → „Emoji ️ im Titel anzeigen“ (Emoji fehlt, Variantenwähler bleibt).
- **Ziel:** Alle Kürzungen/Auffüllungen rechnen in Bildschirmspalten: ostasiatisch breite Zeichen und Emoji 2, kombinierende Zeichen, Variantenwähler (U+FE00–FE0F) und ZWJ (U+200D) 0; ein Cluster mit U+FE0F zählt 2. Emoji bleiben erhalten. Gekürzter Text endet mit „…“; ein breites Zeichen wird nie halbiert.
- **Umsetzung:**
  1. Kern (`TerminalText`, siehe RB-38; sonst neu anlegen): `public static func width(_ s: String) -> Int` und `public static func fit(_ s: String, width: Int, fill: Character = " ", ellipsis: Bool = true) -> String`. Breite je Unicode-Skalar über Bereichstabellen (0: Mn/Me/Cf inkl. FE00–FE0F, 200B–200D; 2: 1100–115F, 2E80–A4CF, AC00–D7A3, F900–FAFF, FE30–FE4F, FF00–FF60, FFE0–FFE6, 1F300–1FAFF, 20000–3FFFD; sonst 1), je Graphem-Cluster höchstens 2. Kein `wcwidth`.
  2. `padPlain` auf `TerminalText.fit` umstellen (Filter `< 0x1F000` entfernen); Aufrufe mit `fill: "─"` ohne Ellipse.
  3. `fit(_:visibleWidth:plain:)` und Kopfzeilen-Abstand (:672) mit `TerminalText.width`.
  4. `Sources/rb/TerminalUI.swift`: eigene Auffüllfunktion (`UI.pad`, ca. Z. 30) ebenfalls umstellen.
- **Tests & Abnahme:** `TerminalKeyTests`: `width("abc") == 3`, `width("天気") == 4`, `width("🌧️") == 2`, `width("☀️") == 2`, `width("e\u{301}") == 1`, Familien-Emoji mit ZWJ == 2; `fit("天気予報", width: 5)` hat Breite 5 und endet mit „…“; `fit("ab", width: 4, fill: "─") == "ab──"`. pty: Zeile mit dem CJK-Titel hat genau 80 Spalten und endet auf „│“; der Emoji-Titel enthält „🌧“.
- **Risiken / Abhängigkeiten:** Terminals sind sich bei einzelnen Emoji-Breiten uneinig. Muss ohne ICU-Besonderheiten unter Linux laufen.

### RB-70 · Cockpit: Eingabefelder zeigen immer die Schreibstelle; Strg-U leert das Feld
- **Priorität:** P2
- **Bereich:** TUI
- **Problem:** Titel, Story, Kriterium, Filter und Befehlszeile werden linksbündig gezeichnet und rechts abgeschnitten (`Sources/rb/TUI.swift:819-820, 842`). Ist der Text länger als das Feld (ca. 51 Zeichen), sieht man weder das zuletzt Getippte noch den Cursor „_“. Beleg: 71 Zeichen getippt, sichtbar „│ Titel: Ein neuer Titel der laenger ist als das Eingabefeld │“; beim Bearbeiten löscht man blind.
- **Ziel:** Jedes aktive Eingabefeld zeigt die Schreibstelle: Passt der Text nicht, wird der Anfang ausgeblendet und mit „…“ markiert („│ Titel: …länger ist als das Eingabefeld breit ist und weiter_ │“). Das nicht aktive Feld zeigt den Anfang (mit „…“ am Ende, wenn gekürzt). Der Cursor bleibt am Textende; neu: Strg-U leert das aktive Feld.
- **Umsetzung:**
  1. `TUI.swift`: `private func fieldView(_ label: String, _ text: String, active: Bool, width: Int) -> String` (Steuerzeichen raus, `\n` als „ ⏎ “; aktiv und zu breit → `label + "…" + Suffix`, genau `width` gefüllt). Breite über `TerminalText.width` (RB-69), sonst `.count`.
  2. :819-820 und :842 auf `fieldView` umstellen; Filter-/Befehlszeile (:765, :767) ebenso (`" /"` bzw. `" :"`).
  3. `Sources/RelayboxCore/TerminalKeys.swift`: Byte 21 (heute nil, Z. 20) → neuer `TerminalKey.clearLine`; in `Key` (:871-889) durchreichen; in Formular/Filter/Befehl/Kriterium das aktive Feld leeren, sonst ignorieren.
- **Tests & Abnahme:** `TerminalKeyTests`: Byte 21 → `.clearLine`. pty: langer Titel → Zeile enthält „…“ am Feldanfang und endet vor dem Rahmen mit „_“; Bearbeiten eines Vorhabens mit langer Beschreibung, Tab ins Feld Story → Zeilenende sichtbar; Strg-U leert das Feld.
- **Risiken / Abhängigkeiten:** Gleiche Zweige wie RB-14.

### RB-71 · Cockpit: Detailansicht zeigt alles und lässt sich blättern
- **Priorität:** P2
- **Bereich:** TUI
- **Problem:** Das Overlay `o` zeigt die Beschreibung als eine hart abgeschnittene Zeile, nur die ersten 5 Kriterien (`criteria.prefix(5)`) und keine Notizen (`Sources/rb/TUI.swift:825-839`); `j`/Leertaste tun nichts (:387-407). Beleg (Vorhaben mit 3 Zeilen Beschreibung, 8 Kriterien, 2 Notizen): sichtbar nur „Erste Zeile der Beschreibung, die absichtlich recht lang is“, Kriterium 1–5, „Anhänge: bild-1.png“. Der Text einer Rückgabe aus der Prüfung ist im Cockpit nirgends lesbar. Fußzeile: „[e] Edit [c] Krit. [g] Screenshot [f] Fertig [x] Lösch“.
- **Ziel:** Blätterbares Fenster (Breite `min(cols - 4, 76)`, Höhe höchstens `rows - 4`) mit umbrochenem Inhalt in dieser Reihenfolge: Titel (fett); Prüfstand wie in der Vorschau („✓ Geprüft (codex): …“ / „✗ Zurückgegeben (codex): …“ / „? Fertig gebaut – wartet auf Zweit-KI-Prüfung“); Leerzeile; Beschreibung mit erhaltenen Zeilenumbrüchen (leer: „Keine Beschreibung.“); „Abnahmekriterien (3 von 8 erfüllt)“ und alle Kriterien als „✓ Text“/„○ Text“; „Anhänge: …“; „Notizen“ mit allen Notizen, neueste zuerst, je „15.12. <Rechner>: Text“ (`[entwickelt-mit:claude] …` als „Gebaut mit claude“; `[pruefung:…]`/`[ungeprueft]`-Notizen nicht doppelt). Blättern mit ↑/↓ bzw. j/k; „ ▲“/„ ▼“ in der Kopfzeile. Unter dem blätterbaren Teil zwei feste Zeilen: „e Bearbeiten · c Kriterium · g Bild anhängen“ / „f Fertig · x Löschen“; Fußzeile „─ [↑↓] Blättern · [Esc] Zurück ─“.
- **Umsetzung:**
  1. `private var detailScroll = 0`, beim Öffnen (:262) auf 0.
  2. `detailLines(_ it: WorkItem, width: Int) -> [(String, String)]` erzeugt den Inhalt; Umbruch über neue Kern-Funktion `TerminalText.wrap(_ s: String, width: Int) -> [String]` (Wortumbruch, überlange Wörter hart teilen, `\n` respektieren).
  3. `renderOverlay` `.itemDetail` ersetzen: sichtbares Fenster ab `detailScroll`, `viewH = min(lines.count, rows - 8)`, darunter die zwei festen Zeilen, Breite 76.
  4. `handleOverlay` `.itemDetail`: `.up`/`k`, `.down`/`j` ändern `detailScroll` (begrenzt).
  5. Vorschau (`previewLines`, :781-793): dritte Zeile „Abnahmekriterien: 3 von 8 erfüllt“, wenn Kriterien vorhanden.
- **Tests & Abnahme:** Kern-Test für `wrap` (Leerzeichen, `\n`, überlanges Wort, leere Eingabe). pty bei 80×24 mit dem Beispiel-Vorhaben: die zweite Beschreibungszeile ist nach höchstens zwei `j` sichtbar; Kriterium 8 und die Notizen sind durch Blättern erreichbar; Kopfzeile zeigt „▼“, solange nicht am Ende; keine Zeile läuft über den Rahmen.
- **Risiken / Abhängigkeiten:** Größter Umbau im Overlay-Code. Nach RB-69 und RB-68; RB-72 baut darauf auf.

### RB-72 · Cockpit: Abnahmekriterien abhaken und entfernen
- **Priorität:** P2
- **Bereich:** TUI
- **Problem:** In der Detailansicht fügt `c` ein Kriterium hinzu (`Sources/rb/TUI.swift:393-394, 408-422`); abhaken oder löschen geht im Cockpit und in der ganzen CLI nicht, obwohl „✓“/„○“ angezeigt werden (:832-834). Die Mac-App kann abhaken (`App/Mac/ItemInspectorView.swift:140`) – der Gleichlauf App/CLI ist hier verletzt.
- **Ziel:** In der Detailansicht hat die Kriterienliste eine Zeilenmarke „›“: ↑/↓ (j/k) bewegen sie durch die Kriterien (am Rand oder ohne Kriterien blättert die Ansicht), Leertaste schaltet das gewählte Kriterium zwischen „✓“ und „○“ um und speichert sofort, `-` entfernt es nach Rückfrage in der Fußzeile „Kriterium entfernen? [j] Ja · [Enter/Esc] Nein“. Die festen Tastenzeilen der Detailansicht nennen zusätzlich „Leer Abhaken · - Kriterium entfernen“.
- **Umsetzung:**
  1. Zustand `detailCriterionIdx`, `confirmRemoveCriterion`; beim Öffnen zurücksetzen.
  2. `handleOverlay` `.itemDetail`: `.char(" ")` → `ctx.pool.update(id:project:) { … checked.toggle() }` (Kriterium über seine `id` neu suchen, nicht über die Position), danach `syncBacklogFile`, `reloadItems()`; Fehler als Meldung zeigen statt `try?`.
  3. `.char("-")` → Rückfrage; `j`/`y` entfernt per `update { $0.criteria.removeAll { $0.id == id } }`.
  4. ↑/↓: Marke bewegen und `detailScroll` nachführen (`ScrollWindow.offset`), sonst blättern.
  5. Render: gewähltes Kriterium mit „›“ und Auswahlhintergrund.
- **Tests & Abnahme:** pty: `o`, Leertaste → erste Kriterienzeile wechselt ✓/○, in der JSON-Datei ändert sich `checked`, `.relaybox/backlog.md` ist aktualisiert; `-` `j` entfernt das Kriterium; `-` Enter entfernt nichts.
- **Risiken / Abhängigkeiten:** Setzt RB-71 voraus (alle Kriterien sichtbar). Die reine CLI-Entsprechung ist RB-73.

### RB-73 · `rb kriterium`: Abnahmekriterien auch per Befehl pflegen
- **Priorität:** P3
- **Bereich:** CLI
- **Problem:** Abnahmekriterien lassen sich in der Mac-App anlegen, abhaken und entfernen (`App/Mac/ItemInspectorView.swift:138-160`), per `rb`-Befehl gar nicht (kein Treffer für „kriterium“ in `Sources/rb/RBMain.swift`). Regel „alles, was die App kann, kann `rb` auch“.
- **Ziel:** `rb kriterium <V-Nr>` listet nummeriert („  1 ✓ Text“ / „  2 ○ Text“; ohne Kriterien: „  Noch keine Abnahmekriterien. Anlegen: rb kriterium <V-Nr> neu "Text"“). `rb kriterium <V-Nr> neu "Text"` → „✓ Kriterium 3 angelegt.“; `rb kriterium <V-Nr> ab <Nr>` schaltet um → „✓ Kriterium 2: erfüllt.“ bzw. „… offen.“; `rb kriterium <V-Nr> entfernen <Nr>` → „✓ Kriterium 2 entfernt.“ Unbekannte Nummer: „✗ Kriterium <Nr> gibt es nicht (1–<n>).“ (Exit 1); unvollständig: „✗ Nutzung: rb kriterium <V-Nr> [neu "Text" | ab <Nr> | entfernen <Nr>]“ (Exit 2).
- **Umsetzung:**
  1. `Sources/rb/WorkflowCommands.swift`: `criterionCommand(args:)` – Vorhaben über `resolveItem`, Änderungen über `ctx.pool.update`, danach `syncBacklogFile`.
  2. `RBMain.swift`: Befehl `kriterium` (Alias `kriterien`) in `commands` und Dispatch; Hilfezeile im Block PROJEKT-BACKLOG: `rb kriterium <V-Nr> […]      Abnahmekriterien zeigen, anlegen (neu), abhaken (ab), entfernen`; README-Befehlsliste ebenso.
- **Tests & Abnahme:** Abnahme im Test-Pool: Folge neu → ab → Liste → entfernen liefert die Zieltexte; JSON und `backlog.md` stimmen; `rb kriterium V-1 ab 99` Exit 1.
- **Risiken / Abhängigkeiten:** Nummern sind Positionen zum Zeitpunkt des Aufrufs (kein Wettlauf-Schutz nötig für einen Einzelbefehl). Bei RB-48 in die Nutzungs-Tabelle aufnehmen.

### RB-74 · Cockpit: vollständige, blätterbare Hilfe in Alltagssprache
- **Priorität:** P2
- **Bereich:** TUI
- **Problem:** `?` zeigt sieben Zeilen mit Paar-Kürzeln wie „v / a      Vorschl. / Split“, „r / q     Refresh / Ende“, „o  Details & Edit“ (`Sources/rb/TUI.swift:848-861`). Es fehlen Esc, Leertaste zum Auf-/Zuklappen, `i`, die Tasten der Detailansicht (e, c, g), die Bedeutung der Zeichen (●/○, Zahl, `*`, „[✓ codex]“ …) und der Hinweis, dass `:` jeden `rb`-Befehl ausführt. Bei schmalen Fenstern wird die rechte Hälfte abgeschnitten; jede Taste schließt.
- **Ziel:** Einspaltige Hilfe, blätterbar mit ↑/↓, schließt mit Esc, q oder ? (andere Tasten tun nichts). Titel „ Tasten im Cockpit “, Fußzeile „─ [↑↓] Blättern · [Esc] Schließen ─“, Breite `min(cols - 4, 76)`; keine Zeile länger als 72 Zeichen. Inhalt wörtlich:
  ```text
  Bewegen
    ↑ ↓  (j k)     Zeile wählen
    Tab  ← →       Spalte wechseln, Gruppe auf-/zuklappen
    Leertaste      Gruppe auf-/zuklappen · Vorhaben markieren
    /              Liste filtern
    Esc            Zurück (Filter, Markierung, Spalte)
  Vorhaben
    n              Neu: Idee, Bug oder Feature
    o  (i)         Details ansehen
                   dort: e Bearbeiten · c Kriterium · g Bild anhängen
    f              Als Fertig markieren
    x              Löschen (mit Rückfrage)
  KI-Sitzungen (starten nur auf Tastendruck)
    Enter          KI für Projekt oder gewähltes Vorhaben starten
    v              Ideen vorschlagen lassen
    a              Vorhaben ausarbeiten lassen
    p              Von einer zweiten KI prüfen lassen
    d              Design oder Bild (nur GPT/Gemini)
    R              Neue Fassung veröffentlichen
  Stand
    s              Stand holen (rb sync)
    u              Stand sichern (rb park)
    r              Anzeige neu laden
  Sonstiges
    :              rb-Befehl für das gewählte Projekt
                   z. B. :archivieren, :archiv, :antriebe
    ?              Diese Hilfe
    q              Beenden
  Zeichen
    ● / ○          Projekt hat geänderte Dateien / keine
    Zahl           offene Vorhaben des Projekts
    *              markiert
    [✓ KI]         geprüft            [✗ KI]  zurückgegeben
    [? ungeprüft]  wartet auf Prüfung
  ```
- **Umsetzung:**
  1. Hilfetext als `private static let helpLines: [String]` (Abschnittsüberschriften fett/Akzent); Kommentar: „Beim Ändern README › Tasten im Cockpit mitziehen.“
  2. `private var helpScroll = 0`; `?` (:285) setzt ihn auf 0.
  3. `handleOverlay` `.help` (:339): ↑/k, ↓/j blättern; Esc, `q`, `?` schließen; alles andere ignorieren.
  4. `renderOverlay` `.help`: Höhe `min(helpLines.count, rows - 6)`, Fenster ab `helpScroll`, „ ▲“/„ ▼“ in der Titelzeile wie bei den Listen (:683-687).
- **Tests & Abnahme:** pty 80×24: nach `?` sind „Tasten im Cockpit“ und „Zeile wählen“ sichtbar, „▼“ zeigt weitere Zeilen; nach mehrfachem `j` erscheint „wartet auf Prüfung“; `x` schließt nicht und löst nichts aus; `Esc` schließt; keine Zeile wird abgeschnitten (auch bei 60×12).
- **Risiken / Abhängigkeiten:** Der Text setzt RB-15 (nur `x` löscht) und RB-65 voraus. Tasten späterer Karten hier nachtragen: RB-77 („Bild↑ Bild↓ · g G“), RB-72 („Leer Abhaken · - entfernen“ in der dort-Zeile). Quelle für RB-112.

### RB-75 · Cockpit: Leerzustände erklären den nächsten Schritt
- **Priorität:** P2
- **Bereich:** TUI
- **Problem:** Bei leerem Pool zeigt das Cockpit zwei leere Spalten („› PROJEKTE (0)“, „BACKLOG“) – kein Wort dazu, wie ein Projekt hinzukommt. `n` öffnet trotzdem „Neu anlegen“; nach Titel + Enter + Enter schließt das Formular kommentarlos, nichts wird angelegt (`Sources/rb/TUI.swift:447`: `guard let proj = selectedProject else { overlay = .none; return }`; :264-266). Ein Projekt ohne Vorhaben zeigt rechts eine leere Fläche (:697, :732).
- **Ziel:** Leerer Pool – links ab Zeile 2: „  Noch kein Projekt.“; rechts drei Zeilen: „  So kommt das erste Projekt dazu:“ / „  im Projektordner  rb projekt add  ausführen“ / „  oder hier  :projekt add <Ordner>  eingeben.“; Vorschau leer. `n`, Enter, `R`, `v`, `a`, `p`, `d`, `s`, `u` ohne Projekt: Statuszeile „Erst ein Projekt hinzufügen: :projekt add <Ordner>“ (kein Overlay, kein Verlassen des Bildschirms; ersetzt „Kein Projekt gewählt.“). Projekt ohne Vorhaben – rechts Zeile 2: „  Noch keine Vorhaben. [n] legt das erste an.“
- **Umsetzung:**
  1. Render links (:696-697): bei `ctx.projects.isEmpty` und `r == 1` Leertext in `Pal.muted`.
  2. Rechts (:731-732): `proj == nil` → drei Zeilen; `proj != nil && items.isEmpty && r == 1` → Leertext; Vorschau-Leertext (:726) bei `proj == nil` weglassen.
  3. `requireProject() -> ProjectEntry?` setzt bei nil die Statuszeile; verwenden bei `n` (:264), s/u/v/a/p/d (:286-315, vor `runExternal`) und in `openAIPicker` (:328).
  4. `saveForm` (:447) bleibt als Absicherung, setzt aber dieselbe Meldung.
- **Tests & Abnahme:** pty mit leerem Pool: Startbild enthält „Noch kein Projekt.“ und „:projekt add <Ordner>“; `n` → kein Overlay, Statuszeile; `s` → bleibt im Cockpit; `:projekt add <Scratch-Git-Ordner>` fügt das Projekt hinzu (ohne gewähltes Projekt wird kein `-p` vorangestellt, :500-505) und es erscheint nach der Rückkehr. Projekt ohne Vorhaben zeigt den Leertext.
- **Risiken / Abhängigkeiten:** Vorschau-Leertexte aus RB-16 sind maßgeblich; Meldungen über RB-63.

### RB-76 · Cockpit: `u` fragt vor dem Sichern nach, wenn Dateien geändert sind
- **Priorität:** P3
- **Bereich:** TUI
- **Problem:** Ein Tastendruck `u` (neben `i` und `j`) verlässt das Cockpit und führt `rb park` für das gewählte Projekt aus: `git add -A`, Commit „relaybox: Stand gesichert (<Rechner>)“ und Übertragen (`Sources/rb/TUI.swift:288-289`). Beleg (Scratch-Projekt mit neuer Datei „entwurf.txt“): nach `u` zeigt `git log` den Commit, `git status` ist leer – ohne Rückfrage; im Cockpit nicht zurückzunehmen. (Geschmacksfrage: das Cockpit wird damit vorsichtiger als `rb park` und die App.)
- **Ziel:** Hat das gewählte Projekt geänderte Dateien, fragt ein Overlay:
  ```
  ╭ Stand sichern ──────────────────────────────────────╮
  │ demo: 2 geänderte Dateien werden als Zwischenstand  │
  │ festgehalten und für die anderen Rechner gesichert. │
  ╰─ [j/Enter] Sichern · [Esc] Abbrechen ───────────────╯
  ```
  (Singular: „1 geänderte Datei wird …“.) Ohne Änderungen startet `u` wie bisher sofort. Abbruch: „Nichts gesichert.“
- **Umsetzung:**
  1. `Overlay` um `.confirmPark`.
  2. `u`: Zahl frisch lesen (`GitSync.gitDirtyCount`); > 0 → `overlay = .confirmPark`, sonst direkt `runExternal { WorkflowCommands.park }`.
  3. `handleOverlay` `.confirmPark`: `j`, `y`, Enter → schließen und parken; Esc/n/q → Meldung.
  4. `renderOverlay`: Text wie im Ziel.
- **Tests & Abnahme:** pty mit Scratch-Projekt (eine Datei ändern): `u` → Overlay mit „1 geänderte Datei“; Esc → Datei weiter geändert, kein neuer Commit; `u` Enter → Commit vorhanden. Sauberes Projekt: `u` läuft ohne Overlay.
- **Risiken / Abhängigkeiten:** Ein Tastendruck mehr. Das stille Überspringen nicht lokaler Projekte behebt RB-47.

### RB-77 · Cockpit: Bild auf/ab, Pos1/Ende und g/G in Listen
- **Priorität:** P3
- **Bereich:** TUI
- **Problem:** In langen Listen (Test: 48 Vorhaben, 39 Projekte) gibt es nur ↑/↓ bzw. j/k. Bild auf/ab, Pos1 und Ende verschluckt der Decoder (`Sources/RelayboxCore/TerminalKeys.swift:8-11, 47-55`: nur A–D); `g`/`G` sind nicht belegt. Beleg (pty): nach 30× `j` steht die Auswahl auf V-24; `ESC[6~` und `ESC[F` ändern nichts.
- **Ziel:** In beiden Spalten: Bild ab/auf bewegen die Auswahl um eine Fensterhöhe der Liste (sichtbare Zeilen minus 1); Pos1 bzw. `g` springt zur ersten, Ende bzw. `G` zur letzten Zeile. In Formularen und Eingabezeilen haben diese Tasten keine Wirkung (`g`/`G` sind dort Text).
- **Umsetzung:**
  1. `TerminalKeys.swift`: `TerminalKey` um `pageUp, pageDown, home, end`; in `decodeEscape` CSI-Parameter mitsammeln: `ESC[5~`, `ESC[6~`, `ESC[H`/`ESC[1~`/`ESC[7~`/`ESC O H`, `ESC[F`/`ESC[4~`/`ESC[8~`/`ESC O F`; alles andere weiter nil. Kommentar Z. 8-11 anpassen.
  2. `TUI.swift`: `Key` (:871-889) erweitern; Hauptschleife: `.pageDown`/`.pageUp` → `moveSelection(±page)`, `.home`/`g` und `.end`/`G` → an Anfang/Ende; `page` über Hilfsfunktion `visibleRows(for:)` (wie in `render()` :660-679 berechnet).
  3. `moveSelection` (:645-654): Delta begrenzen (kein Überlauf).
  4. Hilfe-Overlay: Zeile „  Bild↑ Bild↓      Seitenweise · g / G  Anfang / Ende“.
- **Tests & Abnahme:** `TerminalKeyTests`: die Bytefolgen ergeben die neuen Tasten; `ESC[3~` bleibt nil; bestehende Erwartungen, dass Pos1/Ende ignoriert werden, anpassen. pty: `Tab`, `ESC[F` → letzte Zeile; `ESC[H` → erste; `ESC[6~` verschiebt um eine Fensterhöhe.
- **Risiken / Abhängigkeiten:** Gleicher Decoder wie RB-14 (CSI-Parameter-Sammeln teilen).

### RB-78 · Cockpit: kleine Aktionen laden nicht mehr alle Projekte samt git neu
- **Priorität:** P3
- **Bereich:** TUI
- **Problem:** `reloadMeta()` (`Sources/rb/TUI.swift:528-538`) liest für jedes Projekt alle Vorhaben und ruft zweimal git auf; es läuft nach jedem `f`, Löschen, Anlegen und jeder Rückkehr (:279, :317, :403, :429, :453, :463, :476, :523) – synchron, ohne Anzeige. Gemessen mit 3 lokalen Projekten: 0,53 s von `r` bis „Aktualisiert.“ (bei 20 Projekten hochgerechnet mehrere Sekunden nach jedem `f`, nicht gemessen).
- **Ziel:** Nach Änderungen an Vorhaben (Fertig, Löschen, Anlegen, Bearbeiten, Kriterium) wird nur das betroffene Projekt neu gezählt – kein git-Aufruf. Der volle Neuaufbau läuft nur beim Start, bei `r` und nach Aktionen, die den Bildschirm verlassen; davor zeigt die unterste Zeile „Lade Projekte …“.
- **Umsetzung:**
  1. `reloadMeta()` aufteilen in `reloadProjects()` (Projektliste, Kategorien, alle Zähler, git) und Zählen des gewählten Projekts in `reloadItems()` (:568-574): `itemCounts[proj.name]` aus den geladenen `items` setzen, weiter mit Filter `stage != .done` (wie :533).
  2. Aufrufe :279, :403, :429, :453, :463: nur noch `reloadItems()`.
  3. `r` (:317), `runExternal` (:523), `launchPickedAI` (:476), `init` (:159): vor `reloadProjects()` Statuszeile „Lade Projekte …“ setzen und einmal `render()`.
  4. Keine Hintergrund-Threads.
- **Tests & Abnahme:** pty: Zeit von `f` bis zur Statuszeile unter 0,15 s bei 3 Projekten; der Zähler hinter dem Projektnamen sinkt um 1; `r` zeigt kurz „Lade Projekte …“, dann „Aktualisiert.“
- **Risiken / Abhängigkeiten:** Zähler anderer Projekte und git-Zustand können bis zum nächsten `r` veraltet sein (heute auch). Meldungen über RB-63.

### RB-79 · Cockpit: KI-Auswahl nennt das Ziel und die passende Anzahl
- **Priorität:** P3
- **Bereich:** TUI
- **Problem:** Enter öffnet „KI starten · <Projekt>“. Ob die Sitzung für das gewählte Vorhaben oder nur für das Projekt startet, hängt von der aktiven Spalte ab (`Sources/rb/TUI.swift:469-475`) – das Fenster sagt es nicht. Die Fußzeile lautet immer „[1-4/Enter] Start · [Esc] Abbruch“, auch bei 2 gefundenen KI-CLIs; die Zeilen zeigen „[2] ChatGPT (Codex) (codex)“ (:801-808).
- **Ziel:** Titel: aus der Vorhaben-Spalte „ KI starten · demo · V-2 Zweites Vorhaben “ (Titel gekürzt), aus der Projektspalte „ KI starten · demo (ohne Vorhaben) “, Release „ Neue Fassung veröffentlichen · demo “ (Projektname neu). Fußzeile: bei einer KI „─ [Enter] Start · [Esc] Abbruch ─“, sonst „─ [1-<n>/Enter] Start · [Esc] Abbruch ─“. Zeilen: „[2] ChatGPT (Codex) · codex“, die eingestellte Bau-KI mit „ · Standard“.
- **Umsetzung:**
  1. :801: Titel aus `activePane`, `selectedItem` (dieselbe Bedingung wie :472; nach RB-16 `focusedItem`) und `aiPickerForRelease`.
  2. :805: `"[\(i + 1)] \(d.label) · \(d.cliSlug)"` + „ · Standard“, wenn `d` die eingestellte Bau-KI ist (Wert beim Öffnen in `openAIPicker` :331 merken).
  3. :808: Fußzeile aus `aiPickerDrives.count`.
- **Tests & Abnahme:** pty mit zwei Attrappen: Projektspalte → Titel enthält „(ohne Vorhaben)“, Fußzeile „[1-2/Enter]“; `Tab j Enter` → Titel enthält die V-Nr; mit einer Attrappe → „[Enter] Start“. Nur Esc drücken, nie eine echte KI starten.
- **Risiken / Abhängigkeiten:** Keine.

### RB-80 · Cockpit: Tippfehler in der Befehlszeile `:` bleiben im Cockpit
- **Priorität:** P3
- **Bereich:** TUI
- **Problem:** Jede Eingabe hinter `:` geht ungeprüft an `RBMain.run` (`Sources/rb/TUI.swift:489-507`). `:xyz` schaltet das Cockpit weg, zeigt „✗ Unbekannter Befehl „rb xyz“. …“ auf leerem Schirm und verlangt „Enter drücken, um zu Relaybox zurückzukehren …“. Die Eingabezeile zeigt nur „ :_“ (:767).
- **Ziel:** Eingabezeile: „ :_   rb-Befehl für <Projekt> · [Enter] ausführen · [Esc] abbrechen“ (Hinweis nur, solange nichts getippt ist und die Breite reicht). Ist das erste Wort kein bekannter Befehl, bleibt das Cockpit stehen: „Unbekannter Befehl „xyz“. :hilfe zeigt alle Befehle.“ Bekannte Befehle laufen wie bisher.
- **Umsetzung:**
  1. `Sources/rb/RBMain.swift`: `static let knownCommands: Set<String> = commands ∪ {hilfe, help, version, install, pool}` (`commands` ist bereits `static let`, Z. 15, und bleibt für die Projektnamen-Erkennung unverändert).
  2. `TUI.swift:499-506`: vor `runExternal` prüfen: erstes Token (klein) in `knownCommands` oder beginnt mit „-“; sonst Fehlermeldung in der Statuszeile.
  3. :767: Hinweistext, wenn `commandBuffer.isEmpty`.
- **Tests & Abnahme:** pty: `:xyz` Enter → Rahmen weiter sichtbar, letzte Zeile mit dem Text; `:status` Enter → verlässt den Schirm wie bisher; `:q` beendet.
- **Risiken / Abhängigkeiten:** Neue CLI-Befehle (z. B. RB-73) müssen in `commands` stehen.

### RB-81 · Cockpit: gewähltes Projekt bleibt in der Projektliste erkennbar
- **Priorität:** P3
- **Bereich:** TUI
- **Problem:** Die Hervorhebung der gewählten Projektzeile wird nur bei aktiver Projektspalte gezeichnet (`Sources/rb/TUI.swift:698`: `activePane == .projects && idx == selectedRowIdx`). Nach Tab sehen alle Projektzeilen gleich aus; bei 39 Projekten muss man den Namen aus der Kopfzeile „› BACKLOG · wetterstation“ in der Liste suchen.
- **Ziel:** Die Zeile des gewählten Projekts trägt immer „›“ in der ersten Spalte („› ○ wetterstation      48“). Bei aktiver Projektspalte zusätzlich Auswahlhintergrund + fett wie heute; bei aktiver Vorhaben-Spalte nur „›“ und Akzentfarbe.
- **Umsetzung:**
  1. :698-709: `isCurrent` über `p.name == selectedProject?.name` (liegt die Auswahl auf einer Kategoriezeile, ist das laut `selectedProject`, :621-628, das erste Projekt).
  2. Zeile bauen: erstes Zeichen „›“ bei `isCurrent`; Farbe: aktiv+current → `selBG + acc + bold`, inaktiv+current → `bg + acc`, sonst `bg + text`.
- **Tests & Abnahme:** pty: `rb wetterstation`, Tab → links genau eine Zeile, die mit „│› ○ wetterstation“ beginnt; nach Tab zurück weiterhin genau eine.
- **Risiken / Abhängigkeiten:** Gleiches Zeichen wie RB-67 – zusammen oder direkt danach umsetzen.

### RB-82 · Cockpit-Kopfzeile: „geändert“ statt „offen“, Zahl in der Projektliste erklärt
- **Priorität:** P3
- **Bereich:** TUI
- **Problem:** Oben rechts steht „main · 0 offen · <Rechner>“ (`Sources/rb/TUI.swift:670`) – gemeint sind geänderte Dateien. Direkt darunter zeigt die Projektliste hinter jedem Namen eine unbeschriftete Zahl (:705-707) – das sind offene Vorhaben („wetterstation      48“ neben „0 offen“). Ohne Projektordner steht „- · 0 offen“.
- **Ziel:** Kopfzeile rechts: „main · 2 Dateien geändert · <Rechner>“ (Singular „1 Datei geändert“), ohne Änderungen „main · keine Änderungen · <Rechner>“, ohne Projektordner „noch nicht auf diesem Rechner · <Rechner>“, Ordner da, aber noch kein Commit (Branch „-“): „noch kein Stand · <Rechner>“. Kopfzeile links: „› PROJEKTE (3) · offene Vorhaben“ – Zusatz nur, wenn die tatsächliche Länge (inkl. Zahl und ▲▼) in die Spaltenbreite passt.
- **Umsetzung:**
  1. Beim `reloadMeta` in einem `Set<String> localProjects` merken, welche Projektordner existieren (`FileManager.fileExists`; nicht über `branchCache == "-"` erkennen – das liefert `gitBranch` auch bei Ordnern ohne Commit).
  2. :670: Text nach den vier Fällen bauen.
  3. :693-694: Zusatz anhängen, wenn er passt (`fit()` kürzt nicht); `plain` mitführen.
- **Tests & Abnahme:** pty: sauberes Projekt → „keine Änderungen“; eine Datei ändern + `r` → „1 Datei geändert“ und „●“; Projekt ohne Ordner → „noch nicht auf diesem Rechner“; bei 80 Spalten verrutscht kein Rahmen.
- **Risiken / Abhängigkeiten:** Wortwahl wie RB-51 (Entscheidung 1 im Kopf des Plans).

### RB-121 · `rb` sagt nach zwei Sekunden, dass es den Pool liest
- **Priorität:** P2
- **Bereich:** CLI
- **Problem:** `rb` liest den Pool Datei für Datei und gibt währenddessen nichts aus. Liefert der Sync-Ordner Dateien erst bei Bedarf (bekannter Punkt: iCloud Drive auf einem frisch verbundenen Rechner), wartet `rb status` still. Im echten iCloud wurde das nicht nachgestellt (das hieße, im iCloud-Ordner des Eigentümers zu arbeiten); belegt ist die Mechanik mit einem großen Test-Pool (`$BELEGE/luecken/g3`, 30 000 Vorhaben-Dateien in einem Projekt, 117 MB): erster Lauf `rb status` **52,6 s ohne jede Ausgabe** (danach, aus dem Zwischenspeicher, 4–5 s); die erste Zeile erscheint erst, wenn alles gelesen ist. Jede Datei wird einzeln mit `Data(contentsOf:)` geholt (`Sources/RelayboxCore/TaskPool.swift:157-170`); `status` liest so jedes Projekt (`Sources/rb/WorkflowCommands.swift:137`), das Cockpit beim Start und nach jeder Aktion (`Sources/rb/TUI.swift:528-538`).
- **Ziel:** Dauert das Lesen des Pools länger als 2 Sekunden, erscheint auf stderr (nur wenn stderr ein Terminal ist) die Zeile `• Lese den Pool … Das dauert, wenn der Sync-Ordner Dateien erst herunterladen muss (z. B. iCloud Drive auf einem frisch verbundenen Rechner).`; danach alle 10 Sekunden `• … lese weiter (<n> s)`. Geht es schneller, erscheint nichts. Im Cockpit steht beim Start – vor dem Wechsel in die Vollbild-Ansicht – dieselbe Zeile; beim Neu-Einlesen (`r`) zeigt die Statuszeile vorher „Lese den Pool …“.
- **Umsetzung:**
  1. Kern, neue Datei `Sources/RelayboxCore/SlowNotice.swift`: `public final class SlowNotice: @unchecked Sendable` mit `init(after: TimeInterval = 2, every: TimeInterval = 10, emit: @escaping @Sendable (_ seconds: Int) -> Void)` (startet einen `DispatchSourceTimer` auf einer Hintergrund-Queue) und `func stop()` (idempotent).
  2. `Sources/rb/TerminalUI.swift`: `static func whilePoolLoads<T>(_ body: () -> T) -> T` – legt, wenn `isatty(STDERR_FILENO) != 0`, eine `SlowNotice` an, deren `emit` beim ersten Mal den langen Satz, danach „… lese weiter (<n> s)“ über `Console.writeError` schreibt; `defer { notice.stop() }`.
  3. Aufrufstellen einhüllen: `CLIContext.load()` in `RBMain.run`; die Schleife in `WorkflowCommands.status`; `WorkflowCommands.listIdeas`; im Cockpit den ersten `reloadMeta()` im Initialisierer (`TUI.swift:159`, läuft schon vor `enterTUI()`). Nicht einhüllen: alles, was eine KI oder git startet.
  4. Cockpit `r`: vor `reloadMeta()` die Statusmeldung auf „Lese den Pool …“ setzen und einmal `render()` aufrufen.
- **Tests & Abnahme:** `RelayboxCoreTests`: `SlowNotice(after: 0.05, every: 0.05)` ruft `emit` innerhalb von 0,5 s mindestens zweimal mit steigender Sekundenzahl auf; nach `stop()` kommt kein Aufruf mehr; sofortiges `stop()` → kein Aufruf. Abnahme: Test-Pool mit 30 000 Dateien erzeugen (ein vorhandenes Vorhaben-JSON 30 000-mal mit neuer `id`/`number` kopieren), im Pseudo-Terminal `rb status` → die Zeile erscheint nach etwa 2 s, das Ergebnis danach; im kleinen Test-Pool erscheint sie nicht; `rb status 2>/dev/null | cat` bleibt unverändert.
- **Risiken / Abhängigkeiten:** Der Hinweis erklärt das Warten, verkürzt es nicht (weniger Lesen je Befehl: RB-78 fürs Cockpit). Kein Wort „iCloud“ als Diagnose – der Satz nennt es nur als Beispiel. README-Hinweis: RB-113. Die Mac-App bekommt ihr eigenes „Lade Pool …“ (RB-125).

### RB-122 · `rb rechner`: Namen dieses Rechners anzeigen und ändern
- **Priorität:** P2
- **Bereich:** CLI
- **Problem:** Der Rechnername bestimmt, wohin „Stand sichern“ schreibt (`refs/relaybox/<Rechner>/<Branch>`), lässt sich aber nur ändern, indem man `MACHINE=` in `~/.config/relaybox/config` von Hand einträgt: In `Sources/rb/RBMain.swift` gibt es keinen Befehl dafür (`rb hilfe` nennt keinen), RB-10 muss den Nutzer deshalb in die Datei schicken. Wer den Namen dort ändert, lässt die alten Stände liegen. Beleg (`$BELEGE/luecken/g6`, Konfiguration über ein umgeleitetes Home): mit `MACHINE="alt"` `rb park demo` → „✓ demo: Stand gesichert (1 Dateien) → main auf alt“; Name auf „neu“ geändert, weitergearbeitet (`git commit --amend`), `rb park demo`, dann `rb sync demo` → „✓ demo: Aktuell (main) – Stand von alt weicht ab – nicht übernommen.“ – auf dem Server liegen `refs/relaybox/alt/main` **und** `refs/relaybox/neu/main`, der Hinweis kommt ab jetzt bei jedem `rb sync`, auf jedem Rechner.
- **Ziel:**
  - `rb rechner` zeigt: `Dieser Rechner heißt: <Name>` und gedimmt `Unter diesem Namen sichert „rb park“ deine Arbeit. Ändern: rb rechner <neuer Name>`.
  - `rb rechner <Name>` setzt den Namen (bereinigt wie in RB-28; weicht das Ergebnis von der Eingabe ab: `• Als Name gilt: <bereinigt>`) und überträgt die gesicherten Stände aller Projekte, die auf diesem Rechner liegen, auf den neuen Namen. Ausgabe je Projekt: `✓ demo: 1 gesicherter Stand auf den neuen Namen übertragen.` / `• demo: nichts gesichert.` / `! demo: Server nicht erreichbar – der Stand bleibt unter „alt“ liegen. Nachholen: rb rechner <neu> --von alt`; Abschluss: `✓ Dieser Rechner heißt jetzt „<neu>“.`
  - Liegt unter dem neuen Namen in einem der Projekte schon ein Stand: `✗ Unter dem Namen „<neu>“ liegen auf dem Server schon gesicherte Stände (Projekt <P>) – heißt ein anderer Rechner so? Bitte einen anderen Namen wählen. Es wurde nichts geändert.` (Exit 1).
  - Gleicher Name wie bisher: `• Dieser Rechner heißt schon „<Name>“.` (Exit 0). `rb rechner <Name> --von <alter Name>` überträgt nur (für nachgeholte Projekte).
- **Umsetzung:**
  1. Kern, `Sources/RelayboxCore/GitSync.swift`: `public static func parkedRefs(of machine: String, in dir: String) -> Result<[(ref: String, sha: String)], String>` (`git ls-remote origin "refs/relaybox/<machine>/*"`) und `public static func moveParkedRefs(from old: String, to new: String, in dir: String) -> Result<Int, String>`: je Ref – ist das Objekt lokal unbekannt (`git cat-file -e <sha>` scheitert), erst `git fetch origin <ref>` – dann `git push --atomic origin <sha>:refs/relaybox/<new>/<Rest> :refs/relaybox/<old>/<Rest>`; danach lokal `git update-ref -d refs/relaybox/<old>/<Rest>`. Projekte ohne `origin` zählen als „nichts gesichert“.
  2. Kern: `public enum MachineRename { public static func run(config: RelayboxConfig, projects: [ProjectEntry], newName: String, oldName: String? = nil) -> Report }` – (a) Namen bereinigen (`RelayboxConfig.sanitizedMachineName`, RB-28; leer → Fehler „Der Name darf nicht leer sein.“); (b) für alle lokal vorhandenen Projekte `parkedRefs(of: neu)` – nicht leer → Abbruch mit der ✗-Meldung; (c) Konfiguration speichern (`machineName = neu`, über `save()`; mit RB-32 ohne Umgebungswerte festzuschreiben); (d) je Projekt `moveParkedRefs`. `Report` trägt je Projekt Anzahl oder Problemtext – die Mac-App (RB-129) nutzt dieselbe Funktion.
  3. `Sources/rb/RBMain.swift`: Befehl `rechner` (Alias `machine`) vor dem Laden des Kontexts wie `pool`; Ausgabe wie im Ziel; `printHelp()` und README-Befehlsliste: `rb rechner [Name]               Namen dieses Rechners zeigen oder ändern`.
  4. Meldung aus RB-10 anpassen: den Klammerzusatz „(MACHINE= in ~/.config/relaybox/config)“ ersetzen durch „(rb rechner <neuer Name>, in der Mac-App: Einstellungen › Dieser Rechner)“; README (RB-113): „Den Namen ändert `rb rechner <Name>`.“
- **Tests & Abnahme:** `PoolAndSyncTests` (zwei Klone + Bare-Repo wie bei `testParkAndSyncOnlyFastForwardSameBranch`): als „alt“ parken, `moveParkedRefs(from: "alt", to: "neu")` → im Bare-Repo gibt es `refs/relaybox/neu/main` mit derselben Commit-ID und kein `refs/relaybox/alt/…` mehr; zweiter Klon parkt als „neu“ → `parkedRefs(of: "neu")` ist nicht leer (Grundlage der ✗-Meldung); Branch `feature/x` behält seine `%2F`-Kodierung. Mit `RELAYBOX_CONFIG` (RB-29): `MachineRename.run` schreibt `MACHINE="neu"`, `POOL`/`PROJECTS` bleiben. Abnahme: den Ablauf aus dem Beleg mit `rb rechner neu` statt Handarbeit → `rb sync demo` meldet „Aktuell (main).“ ohne Zusatz.
- **Risiken / Abhängigkeiten:** Braucht Netz zu jedem `origin` (je Projekt zwei bis drei git-Aufrufe; Zeitgrenze aus RB-117). Projekte, die nicht auf diesem Rechner liegen, behalten ihren alten Ref (kommt als Info-Zeile: `• <P>: liegt nicht auf diesem Rechner – übersprungen.`). Die lokal gemerkte Commit-ID aus RB-10 hängt am Branch, nicht am Namen – bleibt gültig. Nach RB-28 und RB-29 umsetzen; RB-10 steht in Stapel 1 und nennt bis hierhin die Datei.

### RB-123 · `rb update`: auf Wunsch nach einer neueren Fassung sehen
- **Priorität:** P3
- **Bereich:** CLI
- **Problem:** Nur die Mac-App sieht nach neuen Fassungen (`GitHubUpdater.checkLatest`, von der CLI nirgends aufgerufen); mit RB-41 fällt die Funktion unter Linux ganz weg. Wer nur `rb` nutzt – unter Linux jeder –, erfährt von einer neuen Fassung nichts; die README nennt für Linux keinen Weg zum Aktualisieren (ergänzt RB-113).
- **Ziel:** `rb update` (Alias `aktualisieren`) fragt **nur auf diesen Befehl hin** bei GitHub nach und meldet:
  - aktuell: `✓ rb <Fassung> ist aktuell.`
  - neuer: `• Neue Fassung <neu> verfügbar (installiert: <alt>).` und darunter – macOS: `Laden: https://github.com/<Repo>/releases/latest`; Linux: `Aktualisieren: im Relaybox-Ordner  git pull && ./scripts/install-linux.sh`
  - nicht erreichbar: `✗ GitHub war nicht erreichbar (<Grund>).` (Exit 1)
  Von selbst fragt `rb` nie nach.
- **Umsetzung:**
  1. Kern, `GitHubUpdater.swift` (plattformübergreifend, ohne FoundationNetworking): `public static func latestVersion(fromTagList output: String) -> String?` – liest die Zeilen von `git ls-remote --tags --refs`, nimmt Tags der Form `v<Zahlen>[.<Zahlen>…]` ohne Zusatz und liefert die höchste Fassung nach `isNewer` (RB-119).
  2. Kern: `public static func checkViaGit(currentVersion: String, repo: String = defaultRepo) -> Result<String?, String>` – `GitSync.runGit(["ls-remote", "--tags", "--refs", "https://github.com/\(repo).git", "v*"], cwd: NSTemporaryDirectory())` (Zeitgrenze aus RB-117); Fehler → `errorReason`; Erfolg → neuere Fassung oder nil.
  3. `Sources/rb/RBMain.swift`: Befehl `update`/`aktualisieren` vor dem Laden des Kontexts; Ausgabe wie im Ziel (`#if os(Linux)` für die zweite Zeile); `printHelp()`, README-Befehlsliste: `rb update                       Nachsehen, ob es eine neuere Fassung gibt`.
- **Tests & Abnahme:** `RelayboxCoreTests`: `latestVersion(fromTagList: "<sha>\trefs/tags/v1.0.0\n<sha>\trefs/tags/v1.2.0\n<sha>\trefs/tags/v1.10.0\n<sha>\trefs/tags/v2.0.0-beta\n<sha>\trefs/tags/sonstiges")` == "1.10.0"; leere Liste → nil. Abnahme (echter, nur lesender Aufruf an das öffentliche Repo; bei der Prüfung lieferte `git ls-remote --tags --refs … 'v*'` genau `refs/tags/v1.0.0`): `rb update` mit Fassung 1.0.0 → „ist aktuell“; ohne Netz → ✗-Zeile, Exit 1.
- **Risiken / Abhängigkeiten:** Braucht `git` (ohnehin Voraussetzung) und kein libcurl – verträgt sich mit RB-41/RB-108. Nach RB-119. Kein Selbst-Update: `rb` lädt und ersetzt nichts.

---

## Stapel 4 – Mac-App: Bedienung & Barrierefreiheit

Für alle Karten dieses Stapels gilt: Die App hat kein Test-Ziel. Nach jeder Karte `cd App && xcodegen generate && xcodebuild -project Relaybox.xcodeproj -scheme Relaybox build` (grün) und – wo ein Fensterbild verlangt ist – die App nur gegen einen Test-Pool starten (`RELAYBOX_POOL`/`RELAYBOX_PROJECTS` auf Scratch-Ordner), nie gegen den echten Pool. Knöpfe, die die Rechner-Konfiguration schreiben (Pool wählen/umziehen/übernehmen), nur mit umgeleiteter Konfiguration (RB-29) auslösen.

**Reihenfolge und Abnahme:** RB-124 steht bewusst vor RB-83 und wird als erste Karte umgesetzt: Sie bringt `scripts/fensterbild.sh` und die Startwerte `RELAYBOX_DEBUG_*`, mit denen sich Eingang, Archiv, Inspektor, Listenansicht, Blätter und Einstellungen ohne Klick aufnehmen lassen. Jede weitere Karte des Stapels nimmt damit **vor** der Änderung ein Vorher-Bild und danach ein Nachher-Bild auf (`build/pruefbilder/RB-<Nr>-vorher.png` / `-nachher.png`) – die Bilder der Prüfung unter `$BELEGE` sind flüchtig und gelten nicht als Vorher-Stand. Wo eine Karte eine „Handprobe“ verlangt, die sich so nicht zeigen lässt (Tastatur-Fokus, Kürzel, VoiceOver, Klickfolgen), setzt die umsetzende KI die Karte um, belegt, was sich per Bild und Code belegen lässt, und führt den Rest in der PR-Beschreibung unter „Vom Eigentümer zu bestätigen“ auf – nicht stillschweigend als erledigt. Die übrigen neuen Karten (RB-125 – RB-135) stehen am Ende des Stapels.

### RB-124 · Mac-App: Zustände ohne Klick erreichbar (nur im Debug-Build) und ein Fensterbild-Skript im Repo
- **Priorität:** P2
- **Bereich:** Mac-App
- **Problem:** Die App hat kein Test-Ziel (`App/project.yml:12-55`), und fast alle Karten dieses Stapels verlangen eine „Handprobe“ oder ein Fensterbild (8 Stellen, z. B. RB-87, RB-93). Eine umsetzende KI kann in der App aber nicht klicken: Eingang, Archiv, Inspektor, Listenansicht, Blätter und Einstellungen sind so weder vorher noch nachher zu zeigen. Das Werkzeug, mit dem die Prüfung Fensterbilder gemacht hat, liegt nur im flüchtigen `$BELEGE`-Ordner; die Vorher-Bilder ebenso. Belegt: In einer Scratch-Kopie mit vier Zeilen Start-Code (Umgebungsvariable → `selectedProjectName`, `prepareArchive(named:)`, Fenstergröße) ließen sich Archiv, Archivieren-Blatt, Fehlermeldung und Mindestgröße ohne Klick aufnehmen (`$BELEGE/luecken/g2/*.png`). Dabei fiel auf: Der Debug-Build trägt dieselbe Bundle-ID wie die installierte App und teilt deren Einstellungen – nach den Probeläufen stand in `defaults read dev.relaybox.mac` die Fenstergröße des Testlaufs („NSWindow Frame main“).
- **Ziel:**
  1. Nur im Debug-Build (`#if DEBUG`) liest die App beim Start Startwerte aus der Umgebung:
     - `RELAYBOX_DEBUG_AUSWAHL` = `eingang` | `archiv` | `<Projektname>`
     - `RELAYBOX_DEBUG_VORHABEN` = `V-3`/`B-2` → Inspektor für dieses Vorhaben des gewählten Projekts offen
     - `RELAYBOX_DEBUG_ANSICHT` = `spalten` | `liste`
     - `RELAYBOX_DEBUG_GROESSE` = `880x560` → Inhaltsgröße des Hauptfensters
     - `RELAYBOX_DEBUG_BLATT` = `archivieren:<Projekt>` | `einstellungen-ki` | `einstellungen-pool` (nach RB-93 zusätzlich `neu-idee` | `neu-bug`)
  2. Der Debug-Build heißt `dev.relaybox.mac.debug` und teilt keine Einstellungen mit der installierten App.
  3. `scripts/fensterbild.sh <bild.png> [--pool <Ordner>] [--neu] [--warten <Sek>] [--fenster <Titel>] [--gh-attrappe ok|nicht-angemeldet|netzfehler]` baut den Debug-Build, startet ihn auf einem Test-Pool mit erfundenen Projekten, nimmt **nur** sein Fenster auf und beendet ihn. `RELAYBOX_DEBUG_*` aus der Umgebung werden durchgereicht.
  4. `scripts/pruef-attrappen/gh`: eine `gh`-Attrappe (nur für Fensterbilder), die `auth status`, `repo list … --archived`, `org list` und `repo view` mit festen Beispieldaten beantwortet und ihre Aufrufe protokolliert; `GH_ATTRAPPE=nicht-angemeldet|netzfehler` schaltet die Fehlerfälle.
- **Umsetzung:**
  1. `App/project.yml`, Ziel `Relaybox`: unter `settings` zusätzlich `configs: { Debug: { PRODUCT_BUNDLE_IDENTIFIER: dev.relaybox.mac.debug } }`.
  2. Neue Datei `App/Mac/DebugStart.swift`, ganz in `#if DEBUG … #endif`: `enum DebugStart { @MainActor static func apply(to store: RelayboxStore) }` – liest die Variablen; setzt `selectedProjectName` (`eingang` → `RelayboxStore.inboxSelection`, `archiv` → `archiveSelection`), `inspectedItemID` (Vorhaben über `tag` im gewählten Projekt suchen), `store.debugLayout` (neue Eigenschaft `var debugLayout: String?`, die `BoardView` – falls gesetzt – statt `@AppStorage("boardLayout")` verwendet, ohne sie zu speichern); Größe: nach 0,8 s `NSApp.windows.first { $0.identifier?.rawValue == "main" }?.setContentSize(…)`; `archivieren:<Projekt>` → `Task { await store.prepareArchive(named:) }` (dafür `prepareArchive(named:)` von `private` auf intern stellen); `einstellungen-*` → `store.debugSettingsTab` setzen und in `ContentView` per `@Environment(\.openSettings)` in einem `.task` öffnen (`SettingsView` bekommt dafür `TabView(selection:)` mit den Marken `ki`/`pool`).
  3. `RelayboxStore.init()`: am Ende `#if DEBUG DebugStart.apply(to: self) #endif`.
  4. `scripts/fensterbild.sh` (bash, `set -euo pipefail`): Repo-Wurzel aus dem Skriptpfad; `POOL=${TMPDIR:-/tmp}/relaybox-fensterbild/pool`, Projekte daneben; `export RELAYBOX_POOL RELAYBOX_PROJECTS NO_COLOR=1` und – sobald RB-29 umgesetzt ist – `RELAYBOX_CONFIG=<Temp-Datei>`; fehlt der Pool oder mit `--neu`: drei Projekte (`wetterstation`, `rezeptbuch`, `vereinsseite`) mit je einem lokalen Bare-Repo als `origin`, per `swift build` gebautem `rb projekt add`, einigen `rb neu`/`rb bug`/`rb fertig` und einer Idee im Eingang anlegen; mit `--gh-attrappe`: zusätzlich drei Archiv-Einträge in `<Pool>/archive/` (einer „war öffentlich“, einer noch in der Projektliste, einer mit sehr langem Namen und liegengebliebenem Ordner) und `PATH="<Repo>/scripts/pruef-attrappen:$PATH"`, `GH_ATTRAPPE=<Modus>`; Build: `cd App && xcodegen generate && xcodebuild -project Relaybox.xcodeproj -scheme Relaybox -configuration Debug -derivedDataPath <Repo>/.build/fensterbild-dd CODE_SIGNING_ALLOWED=NO build`; App-Binary direkt starten (Umgebung wird so vererbt), Fenster-ID über `scripts/fenster-id.swift <PID> [Titel]` suchen (bis 15 s), `sleep <warten>`, `screencapture -x -o -l <ID> <bild.png>`, Prozess per `trap` beenden.
  5. `scripts/fenster-id.swift`: `CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)`, Fenster des PID auf Ebene 0; mit Titel das passende, sonst das größte; gibt die Fenster-ID aus.
  6. `scripts/pruef-attrappen/gh` wie im Ziel (Beispiel-Repos unter dem erfundenen Konto `beispiel`, 25 „weitere“ Repos mit teils langer Beschreibung).
  7. `AGENTS.md` › Pflichtregeln (bei „Oberfläche prüfen“, RB-114): „Fensterbilder macht `scripts/fensterbild.sh` (Test-Pool, nur das Relaybox-Fenster). Zustände ohne Klick: `RELAYBOX_DEBUG_*` (nur Debug-Build, siehe `App/Mac/DebugStart.swift`). Das Terminal braucht dafür die Freigabe „Bildschirmaufnahme“.“
- **Tests & Abnahme:** Je Variable ein Bild: `RELAYBOX_DEBUG_AUSWAHL=archiv scripts/fensterbild.sh a.png --gh-attrappe ok` zeigt das Archiv mit drei Relaybox-Projekten und „Weitere archivierte Repos auf GitHub (25)“; `…=eingang` den Eingang; `RELAYBOX_DEBUG_VORHABEN=V-1` den offenen Inspektor; `RELAYBOX_DEBUG_ANSICHT=liste` die Liste; `RELAYBOX_DEBUG_GROESSE=880x560` ein 880 pt breites Bild; `RELAYBOX_DEBUG_BLATT=archivieren:wetterstation` das Blatt „Projekt „wetterstation“ archivieren?“; `…=einstellungen-pool --fenster Einstellungen` den zweiten Reiter. `defaults read dev.relaybox.mac` ist vor und nach einem Lauf gleich. Im Release-Build wirkt keine Variable (`grep -c 'RELAYBOX_DEBUG' App/Mac/*.swift` nur in `DebugStart.swift`, das ganz unter `#if DEBUG` steht). Die echte `~/.config/relaybox/config` ist nach dem Lauf unverändert (Änderungszeit vergleichen).
- **Risiken / Abhängigkeiten:** Als **erste** Karte des Stapels umsetzen – alle folgenden Karten nehmen ihre Vorher-/Nachher-Bilder damit auf (Vorher-Bild jeweils vor der Änderung erzeugen, Ablage unter `build/pruefbilder/RB-<Nr>-vorher.png`/`-nachher.png`; `build/` ist von git ausgenommen, die Bilder gehören in die PR-Beschreibung). Klicks ersetzt das nicht: Tastatur-Fokus, Kürzel und VoiceOver bleiben Handproben des Eigentümers – diese Abnahmen in den Karten als „vom Eigentümer zu bestätigen“ kennzeichnen statt sie zu überspringen. Die andere Bundle-ID verlangt beim ersten „KI starten“ aus dem Debug-Build eine eigene Automations-Freigabe. Keine persönlichen Werte in Skript und Attrappe. RB-136 baut die App in der CI.

### RB-83 · Projektzustand in der Seitenleiste: Symbol mit Form, Tooltip und VoiceOver-Text statt Farbpunkt
- **Priorität:** P2
- **Bereich:** Mac-App
- **Problem:** Jede Projektzeile zeigt nur einen 7-pt-Punkt: orange bei geänderten Dateien, sonst grün – ohne Text, Tooltip oder VoiceOver-Beschreibung (`App/Mac/ContentView.swift:250-266`). Ein Projekt, das auf diesem Mac nicht vorliegt, und jedes Projekt vor Ende der Git-Abfrage bekommt Grün (`gitStatuses[name]?.dirtyCount ?? 0`). Beleg: `$BELEGE/a11y-doku/sidebar-fehlt.png` (Projekt grün), `rb status` auf demselben Test-Pool: „… [-] nicht lokal 0 Vorhaben“. Derselbe reine Farbpunkt steht im Branch-Chip des Bretts (`App/Mac/BoardView.swift:63-65`). Die Zahl rechts ist unbeschriftet.
- **Ziel:** Symbol je Zustand, Tooltip = VoiceOver-Text:
  - keine geänderten Dateien: `checkmark.circle.fill` grün, „Keine offenen Änderungen“
  - n > 0: `pencil.circle.fill` orange, „1 geänderte Datei noch nicht gesichert“ / „n geänderte Dateien noch nicht gesichert“
  - nicht auf diesem Mac: `arrow.down.circle` in `.secondary`, „Liegt auf diesem Mac noch nicht vor“
  - Zustand noch unbekannt: `circle.dotted` in `.secondary`, „Zustand wird geprüft …“
  VoiceOver-Label der ganzen Zeile: „<Name>, <Tooltiptext>, <n> offene Vorhaben“ (1: „1 offenes Vorhaben“; bei 0 entfällt der Teil). Der Branch-Chip im Brett nutzt dasselbe Symbol.
- **Umsetzung:**
  1. Neue Datei `App/Mac/ProjectState.swift`: `func projectState(_ status: GitSync.ProjectGitStatus?) -> (symbol: String, color: Color, text: String)` mit den vier Fällen (nil → unbekannt, `!existsLocally` → nicht lokal, `dirtyCount > 0` → geändert, sonst sauber). Der Typ heißt `GitSync.ProjectGitStatus` (verschachtelt).
  2. `ContentView.projectRow` (250-266): `Circle()` durch `Image(systemName: state.symbol).font(.caption).foregroundStyle(state.color).help(state.text)` ersetzen; am HStack `.accessibilityElement(children: .combine)` und `.accessibilityLabel(<Zieltext>)`.
  3. `BoardView.swift:63-65`: Kreis durch dasselbe Symbol ersetzen.
  4. `xcodegen generate` (neue Datei).
- **Tests & Abnahme:** Fensterbild mit vier Projekten (sauber, mit geänderter Datei, Eintrag in `projects.conf` ohne Ordner, Bild direkt nach dem Start): vier unterscheidbare Symbole, das fehlende Projekt nicht mehr grün; im Accessibility Inspector liest die Zeile den Zieltext.
- **Risiken / Abhängigkeiten:** Keine Kernänderung. Grundlage für RB-84. Wortwahl nach Entscheidung 1 im Kopf des Plans („geändert“).

### RB-84 · Projekt, das auf diesem Mac nicht vorliegt, wird klar gezeigt und bietet „Jetzt holen“
- **Priorität:** P2
- **Bereich:** Mac-App
- **Problem:** Liegt ein Projekt auf diesem Mac nicht vor, zeigt der Kopf des Bretts einen grünen Punkt mit „–“, und „KI starten“, „Aktionen“ und die Karten-Knöpfe sind aktiv; erst nach dem Klick kommt der Toast „… liegt auf diesem Mac nicht vor – erst „Stand holen“.“ (`App/Mac/RelayboxStore.swift:500-503`). Belege: `$BELEGE/gui-ux/nichtlokal.png`, `$BELEGE/gui-ux/langname.png`; `rb status`: „vereinsseite [-] nicht lokal 0 Vorhaben“. Der Kern liefert `existsLocally` (`Sources/RelayboxCore/GitSync.swift:59-63`), die App wertet es nicht aus (`App/Mac/BoardView.swift:61-75`).
- **Ziel:** Kopf des Bretts: statt des Chips der graue Text „nicht auf diesem Mac“. Direkt unter der Kopfzeile ein neutral graues Hinweisband: „„<Name>“ liegt auf diesem Mac noch nicht vor.“ mit Knopf „Jetzt holen“ (ruft `store.syncProjects(projectName:)`). Hat das Projekt keine Git-Adresse (remote leer oder „-“): „„<Name>“ liegt auf diesem Mac nicht vor und hat keine Git-Adresse.“ ohne Knopf. „KI starten“, „Aktionen“, „Im Terminal (rb) öffnen“, „Im Finder zeigen“, die zwei Karten-Knöpfe und die KI-Knöpfe im Inspektor sind deaktiviert mit Tooltip „Erst holen – das Projekt liegt auf diesem Mac noch nicht vor“. Backlog (Neu, Bearbeiten) bleibt benutzbar.
- **Umsetzung:**
  1. `RelayboxStore.swift`: `func isLocal(_ project: ProjectEntry) -> Bool { gitStatuses[project.name]?.existsLocally ?? true }` (true, solange der Status lädt – kein Flackern).
  2. `BoardView.swift`: Chip (61-75) bei nicht lokal als reiner Text ohne Popover-Knopf; nach dem `Divider()` (ca. Z. 162) das Band; `.disabled(!store.isLocal(project))` + `.help(…)` an den genannten Menüs/Knöpfen (auch `itemCard` 336-347).
  3. `ItemInspectorView.swift:76-114`: KI-Knopfgruppe ebenso deaktivieren.
- **Tests & Abnahme:** Fensterbild mit Test-Pool, in dem ein Projektordner fehlt: Symbol aus RB-83, Band mit „Jetzt holen“, deaktivierte KI-Knöpfe; zweites Bild für ein lokales Projekt: unverändert.
- **Risiken / Abhängigkeiten:** Nach RB-83. Liegt der Pool-Pfad des Projekts außerhalb des Projekte-Ordners, meldet „Jetzt holen“ nach RB-35 den dortigen Text.

### RB-85 · Hinweis nach „Stand holen“ spricht App-Sprache und bietet „Stand sichern“ an
- **Priorität:** P2
- **Bereich:** Mac-App
- **Problem:** Hat ein Projekt geänderte Dateien, zeigt die App nach „Stand holen“ den Kern-Text „<Projekt>: Offene lokale Änderungen – bitte erst mit `rb park` sichern.“ – mit wörtlichen Backticks und Terminal-Befehl, obwohl es den Knopf „Stand sichern“ gibt (`Sources/RelayboxCore/GitSync.swift:185`; `App/Mac/RelayboxStore.swift:455-461`; `App/Mac/ContentView.swift:141-148`). Beleg der Darstellung: `$BELEGE/gui-ux/alert.png`. Weitere Kern-Texte im selben Hinweis: „… und GitHub sind auseinandergelaufen – bitte zusammenführen (nicht vorspulbar)“.
- **Ziel:** Die App formuliert je Projektzeile selbst (die CLI behält ihre Texte):
  - geänderte Dateien: „<Projekt>: Hier liegen ungesicherte Änderungen. Erst „Stand sichern“, dann nochmal „Stand holen“.“
  - auseinandergelaufen: „<Projekt>: Der Stand hier und der gemeinsame Stand sind auseinandergelaufen. Das muss in einer KI-Sitzung zusammengeführt werden.“
  - abweichender gesicherter Stand: „<Projekt>: Der gesicherte Stand von <Rechner> passt nicht zu diesem – er wurde nicht übernommen. Dort erneut „Stand sichern“, dann passt es wieder.“
  - alle anderen Fehler: bisheriger Kern-Text.
  Im ersten Fall hat der Hinweis neben „OK“ den Knopf „Stand sichern“, der `parkProjects` für genau diese Projekte startet.
- **Umsetzung:**
  1. `RelayboxStore.swift:440-463`: `problems = results.filter { !$0.ok || $0.issue != .none }`; `func appLine(for: GitSync.SyncResult) -> String` mit den Texten (Fallunterscheidung über `issue`); `SyncReport` um `parkTargets: [String]` (Projekte mit `.dirty`) erweitern. `techHint` wird in der App nicht gezeigt.
  2. `ContentView.swift:141-148`: ist `parkTargets` nicht leer, zusätzlicher Alert-Knopf „Stand sichern“ (ruft nacheinander `store.parkProjects(projectName:)`).
- **Tests & Abnahme:** Fensterbild des Hinweises (Projekt mit geänderter Datei im Test-Pool, „Stand holen“): kein Backtick, kein „rb“, Knopf „Stand sichern“ vorhanden.
- **Risiken / Abhängigkeiten:** Setzt RB-24 voraus (Enum `SyncIssue`). Hinweise aus RB-25 und RB-23 erscheinen als weitere Zeilen.

### RB-86 · Einstellungen zeigen das Ergebnis ihrer Aktionen an Ort und Stelle
- **Priorität:** P2
- **Bereich:** Mac-App
- **Problem:** „`rb` in ~/.local/bin installieren“, „Pool umziehen …“, „Bestehenden Pool wählen …“ und Speicherfehler der KI-Rollen melden ihr Ergebnis nur über `showToast` – und der Toast wird nur im Hauptfenster gezeichnet (`App/Mac/RelayboxStore.swift:122-141, 541-563`; `App/Mac/ContentView.swift:100-109`; `App/Mac/SettingsView.swift:17-19, 70-72`). Im Einstellungsfenster passiert nach dem Klick sichtbar nichts. Die Toast-Texte enthalten wörtliche Backticks: „Befehl `rb` in ~/.local/bin eingerichtet.“ (:546, :552, :559). Bilder: `$BELEGE/gui-ux/markiert-toast.png`, `$BELEGE/gui-ux/einst1.png`, `$BELEGE/gui-ux/einst2.png`.
- **Ziel:** Jede Aktion in den Einstellungen zeigt ihr Ergebnis dauerhaft direkt unter dem Knopf (kleine Zeile: grün mit `checkmark.circle.fill` bei Erfolg, orange mit `exclamationmark.triangle.fill` bei Fehler), bis die nächste Aktion läuft. Texte ohne Backticks:
  - „Der Terminal-Befehl „rb“ ist eingerichtet (~/.local/bin/rb).“
  - „Der Terminal-Befehl „rb“ war schon eingerichtet.“
  - „In dieser App fehlt der eingebettete Terminal-Befehl „rb“ – bitte Relaybox neu installieren.“
  - „Pool verbunden: <Pfad>“
  - „<n> Dateien umgezogen nach <Pfad>. Der alte Ordner bleibt liegen – du kannst ihn löschen, wenn alle Rechner umgestellt sind.“
  - Fehler: „Das hat nicht geklappt: <Grund>“
  Der Toast im Hauptfenster entfällt für diese Aktionen. Speicherfehler der KI-Rollen stehen im Reiter „KI & CLI (rb)“ unter „KI-Rollen & Regeln“.
- **Umsetzung:**
  1. `RelayboxStore.swift`: `struct ActionResult { var ok: Bool; var text: String }`; `installCLISymlink()`, `setPool(path:)`, `movePool(to:)` geben `ActionResult` zurück (`@discardableResult`) statt zu toasten; der Aufrufer im Hauptfenster (`ContentView.pickPoolFolder`, ca. Z. 329) zeigt das Ergebnis weiter als Toast.
  2. `SettingsView.swift`: `@State private var cliResult: ActionResult?`, `poolResult: ActionResult?`; nach den Knöpfen (17-19, 69-73) `Label(r.text, systemImage: …).font(.caption).foregroundStyle(r.ok ? .green : .orange)`.
  3. Speicherfehler (`changeOrganization` aus RB-22 bzw. `persistOrganization`, Store:202-209) zusätzlich in `var settingsError: String?` ablegen und anzeigen.
  4. `grep -n '`' App/Mac/*.swift`: jeden weiteren Backtick in `showToast(`/String-Variablen genauso ersetzen (Literale in `Text("…")`, `Section("…")`, `Button("…")` rendern als Code-Schrift und bleiben).
- **Tests & Abnahme:** Einstellungsfenster allein geöffnet, Klick auf den Installieren-Knopf (Fall „war schon eingerichtet“ oder umgeleitetes Home) zeigt die Ergebniszeile dort; Fensterbild. Pool-Knöpfe nie gegen den echten Pool auslösen.
- **Risiken / Abhängigkeiten:** Nach RB-31 lautet der Umzugstext „… Der alte Ordner ist als umgezogen markiert; die anderen Rechner bekommen dort einen Hinweis.“ Toast aus RB-21 kann ebenfalls hierher wandern. Nicht Teil dieser Karte: der Knopf „Auf GitHub nach Updates suchen“ (RB-131) und die neuen Reiter-/Picker-Namen (RB-130 – wird jene Karte zuerst umgesetzt, heißt der Reiter hier „KI & Terminal“). `ActionResult` nutzen auch RB-129 und RB-131.

### RB-87 · Markierung, Filter und „Nur Bugs“ gelten je Projekt; „n markiert“ zählt richtig
- **Priorität:** P2
- **Bereich:** Mac-App
- **Problem:** `BoardView(project:)` hat keine eigene Identität je Projekt (`App/Mac/ContentView.swift:79`); `search`, `onlyBugs` und `selectedIDs` bleiben beim Projektwechsel stehen (`App/Mac/BoardView.swift:9-12`). Die Leiste zeigt dann „2 markiert“ mit „Fertig“/„Löschen“, obwohl im sichtbaren Projekt nichts markiert ist; gezählt wird `selectedIDs.count`, gehandelt über `filteredItems` (180-193). Beleg: `$BELEGE/gui-ux/markiert-fremd.png`. Die Listenansicht hat keine Markierkästchen, die Leiste bleibt aber stehen (207-210).
- **Ziel:** Beim Projektwechsel sind Filterfeld, „Nur Bugs“ und Markierung leer. Die Zahl in „n markiert“ ist genau die Zahl der Vorhaben, auf die „Fertig“/„Löschen“ wirken. Blendet der Filter markierte Karten aus: „n markiert (m ausgeblendet)“, die Aktionen wirken auf alle n. Beim Umschalten auf die Listenansicht wird die Markierung aufgehoben.
- **Umsetzung:**
  1. `ContentView.swift:79`: `BoardView(project: project).id(project.name)`.
  2. `BoardView.swift`: `var markedItems: [WorkItem] { store.items(of: project.name).filter { selectedIDs.contains($0.id) } }`; Leiste nutzt `markedItems.count`, Zusatz mit `m = markedItems.count - filteredItems.filter { selectedIDs.contains($0.id) }.count`, wenn m > 0; „Fertig“/„Löschen“ arbeiten auf `markedItems`.
  3. `.onChange(of: layout) { selectedIDs.removeAll() }`; `.onChange(of: store.items(of: project.name).map(\.id)) { _, ids in selectedIDs.formIntersection(ids) }`.
- **Tests & Abnahme:** Handprobe + Fensterbild: Karte in Projekt A markieren, Projekt B wählen → keine Leiste; zurück → keine Leiste. Karte markieren, Filter so setzen, dass sie verschwindet → „1 markiert (1 ausgeblendet)“.
- **Risiken / Abhängigkeiten:** `.id(project.name)` schließt auch ein offenes „Neu“-Blatt beim Projektwechsel (gewollt).

### RB-88 · Vorhaben löschen lässt sich widerrufen
- **Priorität:** P2
- **Bereich:** Mac-App
- **Problem:** Der Papierkorb im Inspektor (`App/Mac/ItemInspectorView.swift:57-65`), in jeder Eingang-Zeile (`App/Mac/InboxView.swift:56-60`) und „Löschen“ für markierte Karten (`App/Mac/BoardView.swift:188-192`) entfernen Vorhaben sofort – ohne Rückfrage, ohne Meldung, ohne Zurück, obwohl Löschen nur `isDiscarded = true` setzt (`App/Mac/RelayboxStore.swift:399-402`). Bild: `$BELEGE/gui-ux/eingang.png` (Papierkorb direkt neben „Projekt zuordnen“).
- **Ziel:** Nach jedem Löschen erscheint unten die Meldung „V-3 gelöscht.“ bzw. „3 Vorhaben gelöscht.“ mit Knopf „Widerrufen“; sie bleibt 8 Sekunden. „Widerrufen“ (auch Menü Bearbeiten › „Löschen widerrufen“, ⌥⌘Z, deaktiviert, wenn nichts zurückzuholen ist) holt genau diese Vorhaben zurück. Keine zusätzliche Rückfrage. ⌘Z in Textfeldern bleibt unberührt.
- **Umsetzung:**
  1. `RelayboxStore.swift`: `var lastDiscarded: [WorkItem] = []`, `var toastAction: ToastAction?` (`enum ToastAction { case undoDiscard }`); `discardItems` merkt sich die Ziele, zeigt die Meldung mit `seconds: 8` (optionaler Parameter an `showToast`); `func undoDiscard()` → `mutateItems(lastDiscarded) { $0.isDiscarded = false }`, danach leeren. `toastAction` beim Ausblenden und bei jedem anderen Toast zurücksetzen.
  2. `ContentView.swift:100-109`: Toast als `HStack { Text(toast); if store.toastAction == .undoDiscard { Button("Widerrufen") { store.undoDiscard() }.buttonStyle(.link) } }`.
  3. `RelayboxApp.swift`, `.commands`: `CommandGroup(after: .undoRedo) { Button("Löschen widerrufen") { store.undoDiscard() }.keyboardShortcut("z", modifiers: [.command, .option]).disabled(store.lastDiscarded.isEmpty) }` – `.undoRedo` **nicht** ersetzen.
- **Tests & Abnahme:** `PoolAndSyncTests`: Vorhaben mit Notiz anlegen, `update { $0.isDiscarded = true }`, danach `update { $0.isDiscarded = false }` → wieder in `loadItems`, Notiz erhalten. Fensterbild der Meldung mit „Widerrufen“; Handprobe im Eingang und im Brett.
- **Risiken / Abhängigkeiten:** `pool.update` findet verworfene Vorhaben (geprüft) und liest die Datei frisch – Zurückholen überschreibt keine fremden Änderungen. Gleiche Toast-Stelle wie RB-100 (nacheinander). `rb` hat kein Zurückholen; im Cockpit schützt die Rückfrage (RB-15).

### RB-89 · „Aus Relaybox entfernen“ fragt nach und sagt, was bleibt
- **Priorität:** P2
- **Bereich:** Mac-App
- **Problem:** Der Kontextmenüpunkt „Aus Relaybox entfernen“ streicht das Projekt ohne Rückfrage aus `projects.conf` im gemeinsamen Pool – also auf allen Rechnern (`App/Mac/ContentView.swift:284-286`; `App/Mac/RelayboxStore.swift:165-175`; `Sources/RelayboxCore/TaskPool.swift:120-129`). Er steht direkt unter „Archivieren …“, das eine ausführliche Bestätigung hat. Danach gibt es keine Meldung.
- **Ziel:** Menüpunkt „Aus Relaybox entfernen …“. Bestätigungsdialog: Titel „„<Name>“ aus Relaybox entfernen?“, Text „Das Projekt verschwindet auf allen deinen Rechnern aus der Projektliste. Der Ordner auf diesem Mac, das Repository und das Backlog im Pool bleiben erhalten. Fügst du den Ordner später wieder hinzu, ist das Backlog wieder da.“, Knöpfe „Abbrechen“ (Standard, Esc) und „Entfernen“ (destruktiv). Danach Meldung: „„<Name>“ ist aus Relaybox entfernt.“
- **Umsetzung:**
  1. `ContentView.swift`: `@State private var projectToRemove: ProjectEntry?`; der Menüpunkt setzt nur die Variable; `.confirmationDialog("„\(name)“ aus Relaybox entfernen?", isPresented: …, titleVisibility: .visible) { Button("Entfernen", role: .destructive) { store.removeProject(name) }; Button("Abbrechen", role: .cancel) {} } message: { Text(…) }`.
  2. `RelayboxStore.swift:165-175`: nach Erfolg `showToast("„\(name)“ ist aus Relaybox entfernt.")`.
- **Tests & Abnahme:** Neuer Test in `PoolAndSyncTests`: Projekt + Vorhaben anlegen, `removeProject`, `projects/<Name>/tasks/*.json` existieren noch; nach `addProject` desselben Namens liefert `loadItems` die Vorhaben wieder (derselbe Test wie in RB-44 – nur einmal anlegen). Fensterbild des Dialogs.
- **Risiken / Abhängigkeiten:** CLI-Gegenstück mit gleichem Wortlaut: RB-44.

### RB-90 · Eingang ist immer sichtbar und nimmt neue Ideen direkt in der App auf
- **Priorität:** P2
- **Bereich:** Mac-App
- **Problem:** Der Eingang erscheint in der Seitenleiste nur, wenn schon etwas darin liegt (`App/Mac/ContentView.swift:179-196`). In der Eingang-Ansicht gibt es keinen Knopf zum Anlegen; der Leertext verweist aufs Terminal: „Hier landen Ideen, die mit `rb neu` außerhalb eines Projektordners angelegt wurden.“ (`App/Mac/InboxView.swift:11-26`), ebenso der Tooltip (:194). Im leeren Pool gibt es keinen Weg, eine Idee festzuhalten, bevor ein Projekt existiert – `rb neu` kann das, der Store auch (`createItem(project: nil, …)`, `RelayboxStore.swift:330`). Bilder: `$BELEGE/gui-ux/eingang.png`, `$BELEGE/gui-ux/leer.png`.
- **Ziel:** „Eingang“ steht immer oben in der Seitenleiste, sobald ein Pool eingerichtet ist (Zähler nur bei > 0). Tooltip: „Ideen, die noch zu keinem Projekt gehören“. Kopfzeile der Eingang-Ansicht rechts: Knopf „Neue Idee“ (Symbol plus). Er öffnet dasselbe Blatt wie im Brett mit Titel „Neue Idee · Eingang“, Feldern „Titel“ und „Beschreibung (optional)“, Knöpfen „Abbrechen“/„Anlegen“. Leerzustand: Titel „Eingang ist leer“, Text „Halte hier Ideen fest, die noch zu keinem Projekt gehören. Später ordnest du sie einem Projekt zu.“, Aktion „Neue Idee“.
- **Umsetzung:**
  1. `ContentView.swift:179`: Bedingung auf `store.config != nil`; Tooltip ersetzen.
  2. Das Anlegen-Blatt aus `BoardView.swift:221-258` in `NewItemSheet(kindTitle:projectName:allowsFeature:onCreate:)` (neue Datei `App/Mac/NewItemSheet.swift`) auslagern und in BoardView weiterverwenden; `xcodegen generate`.
  3. `InboxView.swift`: `@State private var creating = false`; Knopf „Neue Idee“ in der Kopfzeile (nach `Spacer()`, Z. 15) und im Leerzustand; `.sheet(isPresented: $creating) { NewItemSheet(…) { title, details in store.createItem(project: nil, title: title, details: details, isBug: false) } }`.
- **Tests & Abnahme:** Fensterbild leerer Pool mit sichtbarem „Eingang“; Fensterbild Eingang mit Knopf „Neue Idee“; danach zeigt `rb ideen` auf dem Test-Pool die in der App angelegte Idee unter „Eingang“.
- **Risiken / Abhängigkeiten:** Vor RB-92 und RB-93 umsetzen (beide ändern dann `NewItemSheet` bzw. nutzen ⌘N im Eingang).

### RB-91 · Älteren Pool direkt in der App übernehmen
- **Priorität:** P2
- **Bereich:** Mac-App
- **Problem:** Ist der Pool im älteren Format, zeigt die App ein Band mit Knopf „Befehl kopieren“. In die Zwischenablage kommt `rb pool setzen <neuer Ordner> && rb pool importieren '<Pfad>'` – mit einem Platzhalter, den die Shell als Umleitung liest, ohne Rückmeldung nach dem Klick und als reiner Terminal-Weg (`App/Mac/ContentView.swift:46-61`, Befehl Z. 53). Bild: `$BELEGE/gui-ux/altformat.png`. Der Kern hat alles Nötige (`PoolMigration.setPool`, `LegacyPoolImport.run`, `Sources/RelayboxCore/LegacyPoolImport.swift:14-22, 64`; CLI-Ablauf `Sources/rb/RBMain.swift:266-285`).
- **Ziel:** Band-Text: „Dieser Pool ist im älteren Format – seine Vorhaben werden hier nicht angezeigt.“ Knopf: „In neuen Pool übernehmen …“. Klick öffnet die Ordnerauswahl (Titel „Neuen Pool-Ordner wählen“, Knopf „Hierhin übernehmen“, Ordner anlegen erlaubt). Das Ziel darf leer oder ein bestehender Relaybox-Pool sein, aber kein Pool im älteren Format und nicht derselbe Ordner (Fehler: „Bitte einen anderen Ordner wählen – dieser ist selbst ein Pool im älteren Format.“). Danach verbindet die App diesen Mac mit dem neuen Ordner und übernimmt den alten Pool; der alte bleibt unverändert. Ergebnis als Hinweis: Titel „Älterer Pool übernommen“, Text „<p> Projekte, <i> Vorhaben, <f> Features, <k> Kategorien übernommen, <u> schon vorhanden – unverändert. Der alte Ordner <Pfad> ist unverändert. Auf deinen anderen Rechnern wählst du in den Einstellungen unter „Pool & Ablage“ den neuen Ordner.“; übersprungene Einträge als Zeilen „Nicht übernommen: …“. Fehler: Titel „Übernehmen hat nicht geklappt“, Text = Fehlermeldung des Kerns; der alte Pool bleibt eingestellt.
- **Umsetzung:**
  1. `RelayboxStore.swift`: `func importLegacyPool(into newPath: String)`: alten Pfad merken; Ziel prüfen (`LegacyPoolImport.isLegacyPool`, Pfadgleichheit); `try PoolMigration.setPool(path: newPath)`; `LegacyPoolImport.run(from: old, into: TaskPool(poolPath: newPath, machineName: …))` in `Task.detached` mit `busyMessage = "Übernehme älteren Pool …"`; bei Fehler `try? PoolMigration.setPool(path: old)`; `reload()`; Ergebnis in `syncReport` (Felder des Reports inkl. `unchanged`).
  2. `ContentView.swift:51-56`: Knopf ersetzen, `NSOpenPanel` wie in `pickPoolFolder` mit den Texten; `.disabled(store.busyMessage != nil)`.
  3. Unter `XCTestConfigurationFilePath` nichts davon automatisch auslösen.
- **Tests & Abnahme:** Kern: bestehende Tests zu `LegacyPoolImport.run` (wiederholbar). Fensterbild des Bands mit neuem Knopf auf einem Altformat-Test-Pool; den Knopf selbst nur mit umgeleiteter Konfiguration (RB-29) auslösen.
- **Risiken / Abhängigkeiten:** `setPool` schreibt die Rechner-Konfiguration (siehe RB-32). Ersetzt den kopierten Befehl vollständig – die Quoting-Schwäche des alten Befehls entfällt damit.

### RB-92 · Blätter „Neue Idee/Bug/Feature“ und „Neue Kategorie“: Return legt an, Esc bricht ab
- **Priorität:** P2
- **Bereich:** Mac-App
- **Problem:** Im „Neu“-Blatt hat „Anlegen“ kein `.keyboardShortcut(.defaultAction)`, „Abbrechen“ kein `.cancelAction`, das Titelfeld kein `onSubmit` (`App/Mac/BoardView.swift:221-258`): Return tut nichts, Esc schließt nichts. Im Blatt „Neue Kategorie“ legt Return aus dem Feld an (`App/Mac/ContentView.swift:162`), aber Esc fehlt, der Knopf ist nicht als Standard hervorgehoben, und Return mit leerem Feld schließt das Blatt, ohne etwas anzulegen. Nur das Archiv-Blatt macht es richtig (`App/Mac/ArchiveView.swift:182-183`). Bild: `$BELEGE/gui-ux/neu-feature.png`.
- **Ziel:** In beiden Blättern: Esc = „Abbrechen“, Return = „Anlegen“ (hervorgehobener Standardknopf, gesperrt bei leerem Titel/Namen – Return tut dann nichts). Die Einfügemarke steht beim Öffnen im Titel- bzw. Namensfeld. Im mehrzeiligen Beschreibungsfeld fügt Return eine Zeile ein; dort legt ⌘Return an. Beschriftungen im „Neu“-Blatt: „Beschreibung (optional)“ (statt „Story / Beschreibung (optional)“); Schalter bei Feature: „Danach von der KI in einzelne Vorhaben aufteilen lassen (öffnet das Terminal)“.
- **Umsetzung:**
  1. `NewItemSheet` (aus RB-90; sonst `BoardView.swift:235-253`): `Button("Abbrechen") …​.keyboardShortcut(.cancelAction)`, `Button("Anlegen") …​.keyboardShortcut(.defaultAction)`. **Kein** zusätzliches `.onSubmit` am Titelfeld – Return könnte sonst doppelt anlegen (`createItem` hat keinen Doppel-Schutz).
  2. Zweiter, unsichtbarer Auslöser für ⌘Return: am „Anlegen“-Knopf genügt `.defaultAction` für Return; für ⌘Return im `TextEditor` einen versteckten `Button("") { create() }.keyboardShortcut(.return, modifiers: .command).hidden()` ergänzen.
  3. Texte (BoardView 225, 231) wie im Ziel.
  4. `ContentView.swift:157-173`: `.cancelAction`/`.defaultAction` an den Knöpfen; `.onSubmit(createCategory)` am Feld entfernen (der Standardknopf übernimmt Return); `createCategory` schließt bei leerem Namen nicht.
- **Tests & Abnahme:** Handprobe: „Neu“, Titel tippen, Return → genau **ein** neues Vorhaben in „Ideen“; erneut öffnen, Esc → geschlossen, nichts angelegt; leerer Titel + Return → nichts. Dasselbe für „Kategorie“. Return im Beschreibungsfeld bleibt Zeilenumbruch. Fensterbild mit den neuen Texten.
- **Risiken / Abhängigkeiten:** Nach RB-90 (gemeinsames Blatt). Texte sind Teil der Begriffe in RB-103 (dort nicht nochmals ändern).

### RB-93 · Menüpunkte und Tastenkürzel für Neu, Filtern, Neu einlesen, Ansicht, Details schließen
- **Priorität:** P2
- **Bereich:** Mac-App
- **Problem:** Die Menüleiste enthält an eigenen Befehlen nur „Stand holen“ (⌘R) und „Stand sichern“ (⇧⌘S) (`App/Mac/RelayboxApp.swift:17-26`). Neue Idee, neuer Bug, Filterfeld, Pool neu einlesen, Ansicht wechseln und Inspektor schließen gibt es nur als Mausziel (`App/Mac/BoardView.swift:134-143, 168, 198-202`; `App/Mac/ContentView.swift:134-139`; `App/Mac/ItemInspectorView.swift:36-39`).
- **Ziel:** Menü Ablage: „Neue Idee“ ⌘N, „Neuer Bug“ ⇧⌘N, Trennlinie, „Stand holen“ ⌘R, „Stand sichern“ ⇧⌘S, „Neu einlesen“ ⌥⌘R. Menü Bearbeiten: „Filtern …“ ⌘F (setzt die Einfügemarke ins Filterfeld). Menü Darstellung: „Als Spalten“ ⌘1, „Als Liste“ ⌘2, „Details schließen“ (ohne Kürzel im Menü; Esc schließt den Inspektor, wenn kein Feld oder Blatt Esc verbraucht). ⌘N/⇧⌘N wirken auf das gezeigte Projekt; im Eingang legt ⌘N dort an (⇧⌘N gesperrt); ohne Pool, ohne Projekt oder in der Archiv-Ansicht sind sie gesperrt. Der Symbolleisten-Knopf „Aktualisieren“ heißt „Neu einlesen“, Tooltip „Liest Backlog und Projektstände neu ein (⌥⌘R)“.
- **Umsetzung:**
  1. `RelayboxStore.swift`: `var createRequest: CreateRequest?` (`struct CreateRequest: Equatable { let kind: Kind; let id = UUID() }`, Kind idea/bug) und `var focusFilterTick = 0`; `var canCreate: Bool` (Pool vorhanden und Brett oder Eingang sichtbar).
  2. `RelayboxApp.swift`: `CommandGroup(replacing: .newItem)` mit „Neue Idee“/„Neuer Bug“ (`.disabled(!store.canCreate)`), danach die zwei vorhandenen Punkte und „Neu einlesen“ (`store.reload()`, `.keyboardShortcut("r", modifiers: [.command, .option])`); `CommandGroup(after: .textEditing)` „Filtern …“ ⌘F; `CommandGroup(after: .toolbar)` „Als Spalten“/„Als Liste“ (schreiben `UserDefaults.standard.set("columns"/"list", forKey: "boardLayout")`) und „Details schließen“ (`store.inspectedItemID = nil`, deaktiviert bei nil).
  3. `BoardView.swift`: `.onChange(of: store.createRequest)` → `openCreate(.idea/.bug)`, danach auf nil setzen; `@FocusState private var filterFocused`, `.focused($filterFocused)` am Filterfeld, `.onChange(of: store.focusFilterTick) { filterFocused = true }`; `.onExitCommand { store.inspectedItemID = nil }` am Brett. `InboxView` reagiert ebenso auf `createRequest` (nur idea).
  4. `ContentView.swift:134-139`: Beschriftung und Tooltip.
- **Tests & Abnahme:** Handprobe im echten Fenster: jedes Kürzel einmal; ⌘N öffnet „Neue Idee · <Projekt>“, im Eingang „Neue Idee · Eingang“; in der Archiv-Ansicht sind die Neu-Befehle grau; Esc in einem Textfeld des Inspektors schließt ihn nicht ungewollt (Feld verliert erst den Fokus). Menüleiste per Accessibility-Auszug belegen.
- **Risiken / Abhängigkeiten:** Kein Esc-Kürzel im Hauptmenü (würde Esc fensterweit abfangen). Nach RB-90 und RB-92; „Löschen widerrufen“ kommt aus RB-88.

### RB-94 · Inspektor: Verlauf lesbar – übersetzte Marken, Datum und Rechner
- **Priorität:** P2
- **Bereich:** Mac-App
- **Problem:** Unter „NOTIZEN“ stehen die Arbeitsmarken im Rohtext: „[ungeprueft] Fertig gebaut“, „[entwickelt-mit:claude] Sitzung gestartet“, „[pruefung:zurueck:codex] …“; darunter nur der Rechnername, kein Datum (`App/Mac/ItemInspectorView.swift:200-205`; Marken: `Sources/RelayboxCore/Models.swift:119-147`). Bild: `$BELEGE/gui-ux/insp-1280.png`.
- **Ziel:** Abschnitt heißt „VERLAUF & NOTIZEN“. Marken werden übersetzt und mit Symbol gezeigt:
  - `[entwickelt-mit:claude] …` → „Sitzung mit Claude Code gestartet“ (`terminal`)
  - `[ungeprueft] …` → „Fertig gebaut – noch nicht geprüft“ (`questionmark.circle`, orange)
  - `[pruefung:ok:codex] Text` → „Prüfung bestanden (ChatGPT (Codex)): Text“ (`checkmark.seal.fill`, grün)
  - `[pruefung:zurueck:codex] Text` → „Prüfung: zurückgegeben (ChatGPT (Codex)): Text“ (`xmark.octagon.fill`, rot)
  Freie Notizen unverändert. Zweite Zeile jeder Notiz: „<Datum kurz>, <Uhrzeit> · <Rechner>“, z. B. „15.12.2026, 22:00 · <Rechner>“.
- **Umsetzung:**
  1. `Models.swift`: `public enum NoteKind: Equatable { case plain, sessionStarted(DriveKind?), unreviewed, reviewPassed(reviewer: String), reviewRejected(reviewer: String) }` und `public extension ItemNote { var kind: NoteKind; var displayText: String }` – Parsen der Marken an **einer** Stelle; `reviewBadge`/`lastDeveloperDrive` (119-147) darauf umstellen. Prüfer-Name über `DriveKind.fromCLI(kürzel)?.label ?? kürzel`. Unbekannte Marken (z. B. neue aus RB-1/RB-2) fallen auf `.plain`.
  2. `ItemInspectorView.swift:195-205`: Überschrift; je Notiz `Label(n.displayText, systemImage: …)` nach `n.kind`, darunter `Text("\(n.date.formatted(date: .numeric, time: .shortened)) · \(n.machine)")`.
- **Tests & Abnahme:** `RelayboxCoreTests`: `displayText` für die vier Marken und eine freie Notiz; bestehende Badge-Tests bleiben grün. Linux-Lauf. Fensterbild des Inspektors für ein Vorhaben mit allen Markenarten.
- **Risiken / Abhängigkeiten:** Die Marken im Pool bleiben unverändert (Format für andere Rechner). RB-3 und RB-18 ändern dieselbe Stelle in `Models.swift` – danach umsetzen. Die Detailansicht im Cockpit (RB-71) kann `displayText` mitnutzen.

### RB-95 · „Wieder aktivieren“ im Archiv fragt nach
- **Priorität:** P2
- **Bereich:** Mac-App
- **Problem:** Im Archiv steht an jeder Zeile „Wieder aktivieren“, auch unter „Weitere archivierte Repos auf GitHub“. Ein Klick hebt ohne Rückfrage die Archivierung auf GitHub auf, trägt das Projekt für alle Rechner ein und klont es (`App/Mac/ArchiveView.swift:144-148`; `App/Mac/RelayboxStore.swift:300-325`; `Sources/RelayboxCore/ProjectArchive.swift:510-591`). Was passiert, steht nur im Tooltip. Im Fenster angesehen mit einer `gh`-Attrappe im Suchpfad (Bild `$BELEGE/luecken/g2/archiv-voll.png`): In der Liste „Weitere archivierte Repos auf GitHub (25)“ trägt jede der 25 fremden Zeilen den Knopf „Wieder aktivieren“.
- **Ziel:** Knopf „Wieder aktivieren …“. Dialog: Titel „„<Name>“ wieder aktivieren?“, Text „Auf GitHub wird die Archivierung aufgehoben. Das Projekt kommt zurück in die Projektliste (auf allen deinen Rechnern) und wird auf diesen Mac geholt.“; war es vorher öffentlich, zusätzlich: „Es bleibt auf GitHub privat – vor dem Archivieren war es öffentlich.“; ohne Relaybox-Eintrag zusätzlich: „Dieses Repository war bisher kein Relaybox-Projekt.“ Knöpfe „Abbrechen“ (Esc) und „Wieder aktivieren“ (Return). Tooltip des Knopfs: „Holt das Projekt zurück in Relaybox und auf diesen Mac.“
- **Umsetzung:**
  1. `ArchiveView.swift`: `@State private var entryToReactivate: ArchiveEntry?`; der Knopf (144) setzt die Variable; `.confirmationDialog(…, presenting: entryToReactivate) { entry in Button("Wieder aktivieren") { Task { await store.reactivate(entry) } }.keyboardShortcut(.defaultAction); Button("Abbrechen", role: .cancel) {} } message: { entry in Text(…) }` mit den Bausteinen (Felder des Eintrags für „war öffentlich“ und „hat Relaybox-Eintrag“ verwenden, wie sie die Zeile für ihre Plaketten nutzt).
  2. `.help`-Texte kürzen.
  3. `RelayboxStore.reactivate` (`App/Mac/RelayboxStore.swift:300-301`): Ist die App gerade beschäftigt, nicht mehr still zurückkehren, sondern wie `performArchive` melden: „Relaybox ist gerade beschäftigt – bitte gleich nochmal.“ (mit dem Dialog kann der Knopf gedrückt werden, während inzwischen etwas anderes läuft).
- **Tests & Abnahme:** Keine Kernänderung. Archiv-Ansicht nie gegen echtes GitHub ansehen: `RELAYBOX_DEBUG_AUSWAHL=archiv scripts/fensterbild.sh … --gh-attrappe ok` (RB-124) zeigt die Liste mit dem Knopf „Wieder aktivieren …“; der Dialog selbst braucht einen Klick – Handprobe mit der Attrappe (vom Eigentümer zu bestätigen) oder ein zusätzlicher Startwert im Debug-Build.
- **Risiken / Abhängigkeiten:** Texte müssen zu `ProjectArchive.reactivate` passen (Sichtbarkeit bleibt privat); siehe auch RB-37. Gleiche Datei wie RB-126 – RB-128 (Zeilen-Aufbau, GitHub-Hinweis, Datum).

### RB-96 · Karten im Brett sind per Tastatur und VoiceOver zu öffnen
- **Priorität:** P2
- **Bereich:** Mac-App
- **Problem:** Eine Karte öffnet den Inspektor nur über `.onTapGesture` auf einem VStack (`App/Mac/BoardView.swift:295-354`, Z. 353). Sie ist kein Knopf, nicht fokussierbar und hat keine Bedienhilfen-Aktion: Mit Tab/Leertaste oder VoiceOver lässt sich kein Vorhaben öffnen – Beschreibung, Kriterien, Notizen, Stufe und Löschen sind ohne Maus unerreichbar. Die Auswahl zeigt nur ein 2-pt-Farbrand (Z. 352). `grep` nach `.focusable`, `.accessibilityAction`, `onKeyPress` in `App/Mac`: keine Treffer.
- **Ziel:** Der Text-Teil jeder Karte ist ein echter Knopf: per Tab erreichbar (bei eingeschalteter Tastaturnavigation), Return/Leertaste öffnet den Inspektor. VoiceOver liest z. B. „V-1, Regenmenge pro Stunde anzeigen, Bauen, Ungeprüft, 1 von 2 Kriterien erfüllt“ als Taste und meldet „ausgewählt“, wenn der Inspektor sie zeigt. Markieren, „Mit KI bearbeiten“ und „Prüfen“ bleiben eigene Knöpfe daneben. Aussehen unverändert.
- **Umsetzung:**
  1. `itemCard`: Kopf-/Textteil (Nummer, Titel, Plaketten) in `Button { store.inspectedItemID = item.id } label: { … }.buttonStyle(.plain)` legen, `.contentShape(Rectangle())`; `.onTapGesture` am Container entfernen. Die inneren Knöpfe bleiben Geschwister (nicht im Label des Buttons).
  2. Am Button `.accessibilityLabel(cardLabel(item))` und `.accessibilityAddTraits(isInspected ? .isSelected : [])`.
  3. `private func cardLabel(_ item: WorkItem) -> String`: mit „, “ verbinden: `item.tag`, `item.title`, `item.stage.label`, Prüfzustand („Geprüft von <KI>“ / „Zurückgegeben von <KI>“ / „Ungeprüft“ / nichts), bei Kriterien „<erfüllt> von <n> Kriterien erfüllt“, bei Anhängen „<n> Anhänge“ (1: „1 Anhang“).
- **Tests & Abnahme:** Handprobe auf Test-Pool: Tastaturnavigation an, mit Tab auf eine Karte, Leertaste öffnet den Inspektor; mit VoiceOver ansteuern, VO-Leertaste öffnet, Ansage entspricht dem Zieltext; die inneren Knöpfe sind einzeln erreichbar. Accessibility Inspector: Rolle Taste, Aktion „Drücken“.
- **Risiken / Abhängigkeiten:** Klickfläche prüfen (ganze Karte außer den inneren Knöpfen soll weiter öffnen). Gleiche Zeilen wie RB-99, RB-101, RB-102 – nacheinander. Liste: RB-97.

### RB-97 · Listenansicht und Eingang: Auswahl mit Pfeiltasten, gewählte Zeile hervorgehoben
- **Priorität:** P2
- **Bereich:** Mac-App
- **Problem:** Brett-Liste und Eingang sind `List` ohne Auswahl; der Inspektor öffnet nur per `.onTapGesture` (`App/Mac/BoardView.swift:208-210, 356-366`; `App/Mac/InboxView.swift:28-30, 62-63`). Pfeiltasten bewegen nichts, VoiceOver kann die Zeile nicht auslösen, die im Inspektor gezeigte Zeile ist nicht hervorgehoben.
- **Ziel:** Beide Listen nutzen die Standard-Auswahl von macOS: Klick oder Pfeil hoch/runter wählt eine Zeile, sie ist hervorgehoben und der Inspektor zeigt sie; VoiceOver sagt „ausgewählt“. Knöpfe in der Zeile („Projekt zuordnen“, Papierkorb) funktionieren weiter und schalten die Auswahl nicht um.
- **Umsetzung:**
  1. `BoardView.swift`: `@Bindable var store = store` im Body; `List(filteredItems, selection: $store.inspectedItemID) { item in itemRow(item) }`; in `itemRow` `.contentShape(Rectangle())` und `.onTapGesture` entfernen.
  2. `InboxView.swift`: ebenfalls `@Bindable var store = store`; `List(store.inboxItems, selection: $store.inspectedItemID)`; Zeilen 62-63 entfernen; Knöpfe in der Zeile mit `.buttonStyle(.borderless)`.
- **Tests & Abnahme:** Handprobe: Ansicht auf Liste, in die Liste klicken, Pfeil runter wechselt Zeile und Inspektor; im Eingang dasselbe, danach „Projekt zuordnen“ in einer Zeile auslösen (Auswahl bleibt); nach Projektwechsel steht keine fremde Auswahl.
- **Risiken / Abhängigkeiten:** Der Inspektor speichert beim Wechsel wie heute (`.id(item.id)`/`onDisappear`). RB-98 baut die Liste danach in Abschnitte um.

### RB-98 · Listenansicht nach Stufe gegliedert, Titel bündig, mit KI-Knöpfen
- **Priorität:** P3
- **Bereich:** Mac-App
- **Problem:** Die Listenansicht zeigt alle Vorhaben in Anlage-Reihenfolge: „Fertig“ steht zwischen „Ideen“ und „Bauen“, die Stufe ist ein kleines graues Wort am Rand; die Nummern-Spalte hat keine feste Breite (Titel springen), Zeilen haben keine KI-Knöpfe (`App/Mac/BoardView.swift:207-210, 356-366`). Bild: `$BELEGE/gui-ux/voll-liste.png`.
- **Ziel:** Drei Abschnitte: „Bauen (n)“, „Ideen (n)“, „Fertig (n)“ – „Fertig“ anfangs eingeklappt. Jeder Abschnittskopf ist ein Knopf mit Pfeil (auf-/zuklappen). Nummern-Spalte fest 48 pt, linksbündig; das Wort der Stufe entfällt. Am Zeilenende bei nicht fertigen Vorhaben dieselben zwei Knöpfe wie auf der Karte („Mit KI bearbeiten“, „Mit Zweit-KI prüfen“).
- **Umsetzung:**
  1. `BoardView.swift:207-210`: `List(selection: $store.inspectedItemID) { ForEach([Stage.build, .ideas, .done], id: \.self) { stage in … } }` – je Stufe ein eigener Kopf als `Button` (Chevron `chevron.right`/`chevron.down` + „<Stufe> (n)“, `.buttonStyle(.plain)`), der den Zustand in `@AppStorage("listCollapsedStages")` (Vorgabe „done“) schaltet; Zeilen per `if` nur bei aufgeklapptem Abschnitt. `Section(isExpanded:)` nicht verwenden (zeigt außerhalb des Sidebar-Stils kein Dreieck).
  2. `itemRow`: `Text(item.tag).frame(width: 48, alignment: .leading)`; `Text(item.stage.label)` entfernen; die zwei Knöpfe aus `itemCard` (336-347) in `itemActions(_:)` ziehen und hier wiederverwenden (`.buttonStyle(.borderless)`).
- **Tests & Abnahme:** Fensterbild der Liste auf einem gefüllten Test-Pool: drei Abschnitte, Titel bündig; „Fertig“ lässt sich auf- und zuklappen; Pfeil hoch/runter wechselt das Vorhaben im Inspektor.
- **Risiken / Abhängigkeiten:** Nach RB-97. Die Liste hat weiter keine Mehrfachmarkierung (siehe RB-87).

### RB-99 · Symbol-Knöpfe bekommen Namen und Tooltip
- **Priorität:** P2
- **Bereich:** Mac-App
- **Problem:** Viele Knöpfe bestehen nur aus `Image(systemName:)` ohne `.accessibilityLabel`, mehrere auch ohne `.help`; zwei heißen nur „+“; der Ansicht-Umschalter hat zwei unbeschriftete Segmente. Stellen: `App/Mac/BoardView.swift:155, 170, 198-201, 274, 300-307, 339-346`; `App/Mac/ItemInspectorView.swift:36-39, 63, 138-146, 150-153, 160, 198`; `App/Mac/InboxView.swift:56-60`; `App/Mac/ArchiveView.swift:125-126, 129-133`. (SwiftUI leitet für manche Symbole selbst einen Namen ab – verlässlich und deutsch ist das nicht.)
- **Ziel:** Jeder Symbol-Knopf hat einen Namen (VoiceOver) und denselben Text als Tooltip. Brett: „Weitere Aktionen“, „Filter leeren“, Segmente „Spalten“/„Liste“, „Neue Idee“ (Plus in der Spalte Ideen), Kästchen „<V-Nr> markieren“ mit Wert „markiert“/„nicht markiert“ (Tooltip „Für „Fertig“ oder „Löschen“ markieren“), „Mit KI bearbeiten (<V-Nr>)“, „Mit Zweit-KI prüfen (<V-Nr>)“. Inspektor: „Schließen“, „Vorhaben löschen“, Kriterium: Name = Kriteriumstext, Wert „erfüllt“/„offen“, „Kriterium entfernen“, „Kriterium hinzufügen“ (statt „+“), „Notiz hinzufügen“ (statt „+“). Eingang: „Idee löschen“. Archiv: „Auf GitHub ansehen“, „Im Finder zeigen“.
- **Umsetzung:**
  1. `BoardView.swift`: 155 `Label("Weitere Aktionen", systemImage: "ellipsis.circle").labelStyle(.iconOnly)` + `.help`; 170 `.accessibilityLabel("Filter leeren").help("Filter leeren")`; 199-200 `Image(systemName: "rectangle.split.3x1").accessibilityLabel("Spalten").tag("columns")`, analog „Liste“, und `.help("Ansicht: Spalten oder Liste")` am Picker; 274, 300-307, 339/344 wie im Ziel (`.accessibilityValue` am Kästchen).
  2. `ItemInspectorView.swift`: 36, 63, 138 (`.accessibilityLabel(c.text).accessibilityValue(c.checked ? "erfüllt" : "offen")`), 150; 160 und 198: `Button(action: …) { Image(systemName: "plus") }` mit Label + Tooltip.
  3. `InboxView.swift:58`, `ArchiveView.swift:125, 129`: Labels + Tooltips.
- **Tests & Abnahme:** `grep -n 'Image(systemName' App/Mac/*.swift`: jeder Treffer in einem Button/Menu/Link-Label hat `.accessibilityLabel` oder ist ein `Label(…)`. Stichprobe mit Accessibility Inspector (Brett, Inspektor): keine Taste ohne Namen. Im echten Fenster zeigt der Umschalter weiter nur Symbole.
- **Risiken / Abhängigkeiten:** Keine Verhaltensänderung. Gleiche Zeilen wie RB-96, RB-101, RB-102, RB-17.

### RB-100 · Meldungen werden von VoiceOver angesagt und bleiben lange genug stehen
- **Priorität:** P2
- **Bereich:** Mac-App
- **Problem:** Alle Rückmeldungen und Fehler erscheinen als Kapsel unten im Fenster und verschwinden nach festen 3,5 Sekunden, ohne Bedienhilfen-Ansage (`App/Mac/RelayboxStore.swift:569-575`; Anzeige `App/Mac/ContentView.swift:100-109`). Lange Fehlertexte (bis ca. 120 Zeichen, z. B. „Konnte Einstellungen nicht speichern: … – ist der Pool-Ordner erreichbar?“) sind in 3,5 s kaum zu lesen.
- **Ziel:** Jede Meldung wird zusätzlich über VoiceOver angesagt. Dauer nach Länge: mindestens 3,5 s, plus 0,06 s je Zeichen über 40, höchstens 10 s. Lange Texte umbrechen (bis 3 Zeilen, höchstens 520 pt breit) auf einem abgerundeten Rechteck statt einer Kapsel.
- **Umsetzung:**
  1. `RelayboxStore.swift`: `static func toastDuration(for text: String) -> Double { min(10, 3.5 + Double(max(0, text.count - 40)) * 0.06) }`; `showToast`: nach `toastMessage = msg` `AccessibilityNotification.Announcement(msg).post()`; Dauer aus der Funktion (ein ausdrücklich übergebener Wert, z. B. 8 s aus RB-88, hat Vorrang).
  2. `ContentView.swift:102`: `Text(toast).lineLimit(3).multilineTextAlignment(.center).frame(maxWidth: 520)`, Hintergrund `RoundedRectangle(cornerRadius: 14)`.
- **Tests & Abnahme:** Handprobe mit VoiceOver: Ordner ohne `.git` in die Seitenleiste ziehen → „„x“ ist kein Git-Projekt (kein .git-Ordner).“ wird angesagt. Fensterbild mit einem langen Fehlertext (drei Zeilen, nicht abgeschnitten).
- **Risiken / Abhängigkeiten:** Gleiche Stelle wie RB-88.

### RB-101 · Farbige Kapseln: Text in Schwarz/Weiß, Farbe im Hintergrund – Kontrast ≥ 4,5:1
- **Priorität:** P2
- **Bereich:** Mac-App
- **Problem:** Alle Kapseln (Vorhaben-Nummer, Spaltenzähler, Prüf-Plakette, Archiv-Plaketten, Zusatz am Branch-Chip) setzen Systemfarbe als Text auf dieselbe Farbe mit 10–14 % Deckkraft. Gemessen am echten Fenster im hellen Modus (`$BELEGE/a11y-doku/board-light.png`): „Geprüft (codex)“ 1,99:1, „V-4“ 2,00:1, Zähler Fertig 1,99:1, „Ungeprüft“ 2,06:1, „Zurückgegeben (codex)“ 2,97:1, „B-2“ 3,01:1, „V-1“ 3,04:1; dunkel (`$BELEGE/a11y-doku/board-dark.png`) 3,9–6,5:1. Schrift 10–11 pt, nötig wären 4,5:1. Code: `App/Mac/BoardView.swift:69, 267-271, 309-313, 358, 368-384`; `App/Mac/ItemInspectorView.swift:27-31, 227-240`; `App/Mac/InboxView.swift:37-39`; `App/Mac/ArchiveView.swift:100, 153-159`.
- **Ziel:** Text in allen getönten Kapseln und Bannern steht in `.primary`; die Bedeutungsfarbe bleibt im Kapsel-Hintergrund (Deckkraft 0,20) und im Symbol. Wortlaut unverändert. In Listenzeilen (Brett-Liste, Eingang) bekommt die Nummer dieselbe Kapsel statt nacktem Farbtext. Ergebnis ≥ 4,5:1 in beiden Modi.
- **Umsetzung:**
  1. Neue Datei `App/Mac/TintedPill.swift`: `struct TintedPill: View { let text: String; let color: Color; var systemImage: String? = nil; var font: Font = .caption2.weight(.semibold) }` – `HStack(spacing: 4) { optionales Image in color; Text(text).foregroundStyle(.primary) }`, Padding h6/v2, `.background(Capsule().fill(color.opacity(0.20)))`.
  2. `BoardView.swift`: `reviewBadgePill` (368-384), Nummern-Kapsel (309-313), Spaltenzähler (267-271), `itemRow`-Nummer (358) auf `TintedPill`; Zusatz am Chip (69) in `.primary`.
  3. `ItemInspectorView.swift`: Kopf-Nummer (27-31) auf `TintedPill`; `reviewBanner` (227-240): Text in `.primary`, Symbol in der Bedeutungsfarbe.
  4. `InboxView.swift:37-39` und `ArchiveView.swift` (`badge(_:color:)`, auch die Plaketten mit `.secondary`) auf `TintedPill`.
  5. `xcodegen generate`.
- **Tests & Abnahme:** Fensterbild hell und dunkel (System-Erscheinungsbild umschalten) mit Vorhaben in allen drei Prüfzuständen; Kontrast Text/Kapsel je Kapsel ≥ 4,5:1 nachmessen (Pixelwerte wie in der Belegmessung).
- **Risiken / Abhängigkeiten:** Rein optisch. Gleiche Zeilen wie RB-99, RB-96, RB-103 (Chip-Text) – nacheinander.

### RB-102 · Markier-Kästchen und Karten-Knöpfe erreichen 3:1 Kontrast
- **Priorität:** P3
- **Bereich:** Mac-App
- **Problem:** Das Markier-Kästchen der Karten ist `.secondary.opacity(0.5)`: gemessen 1,66:1 (hell) bzw. 2,13:1 (dunkel). Die zwei Karten-Knöpfe sind klein (caption) und farbig: Schild grün ca. 2,1:1, Terminal blau ca. 2,8:1 auf Weiß (`App/Mac/BoardView.swift:303-305, 339-346`; Messung an `$BELEGE/a11y-doku/board-light.png`, `board-dark.png` im selben Ordner; die Werte der Knöpfe sind Größenordnungen). Für Bedienelemente gelten 3:1.
- **Ziel:** Kästchen unmarkiert in `.secondary` (ohne zusätzliche Deckkraft), markiert in Akzentfarbe. Die beiden Karten-Knöpfe in `.secondary` und `.font(.callout)`; Tooltips unverändert.
- **Umsetzung:**
  1. `BoardView.swift:305`: `.foregroundStyle(isMarked ? Color.accentColor : Color.secondary)`.
  2. :340 und :345: `.font(.callout).foregroundStyle(.secondary)`.
- **Tests & Abnahme:** Fensterbild hell/dunkel; Kästchen und beide Symbole gegen den Kartenhintergrund ≥ 3:1 nachmessen.
- **Risiken / Abhängigkeiten:** Gleiche Zeilen wie RB-99.

### RB-103 · App-Texte ohne Git- und Entwicklerjargon; „geändert“ statt „offen“ für Dateien
- **Priorität:** P2
- **Bereich:** Mac-App
- **Problem:** Tooltip „Stand sichern“: „Sichert offene Arbeit auf refs/relaybox/* (⇧⌘S)“ (`App/Mac/ContentView.swift:132`); Popover am Branch-Chip: „Git-Sync · <Projekt>“ mit „Branch: main · 0 offene Dateien“ (`App/Mac/BoardView.swift:79-81`, Bild `$BELEGE/gui-ux/popover.png`); Menü „Zweit-KI prüfen & autark übernehmen“ (:123); Inspektor „Ausarbeiten & Splitten“ – bei 340 pt abgeschnitten zu „Ausarbeiten & Spli…“ (`App/Mac/ItemInspectorView.swift:103`, Bild `$BELEGE/gui-ux/insp-1280.png`). „offen“ bedeutet zweierlei: am Chip „· 2 offen“ = geänderte Dateien (:69), in Seitenleiste/Archiv = offene Vorhaben.
- **Ziel:** Genaue Texte:
  - Tooltip „Stand holen“: „Holt den aktuellen Stand deiner anderen Rechner für alle Projekte (⌘R)“
  - Tooltip „Stand sichern“: „Sichert angefangene Arbeit aller Projekte, damit ein anderer Rechner weitermachen kann (⇧⌘S)“
  - Chip: „main · 2 geändert“ (bei 0 nur „main“); Tooltip des Chips: „Stand dieses Projekts holen oder sichern“
  - Popover: Überschrift „Stand von <Projekt>“; Zeile „Zweig main · 2 geänderte Dateien“ (1: „1 geänderte Datei“), bei 0 „Zweig main · keine offenen Änderungen“, ohne Ordner „Liegt auf diesem Mac noch nicht vor“; unter den Knöpfen klein grau: „Gilt nur für dieses Projekt.“
  - Menü Aktionen: „Mit Zweit-KI prüfen und bei Erfolg als Fertig übernehmen“
  - Inspektor-Knöpfe: „Ausarbeiten“ (Tooltip „Von der KI ausarbeiten und in einzelne Vorhaben aufteilen lassen“) und „Design“ (Tooltip „Entwurf mit <Name der Design-KI> – nur GPT oder Gemini“)
- **Umsetzung:**
  1. `ContentView.swift:125, 132`: Tooltips.
  2. `BoardView.swift:69`: `Text("· \(d) geändert")`; :79-81 Überschrift und Zeile (Hilfsfunktion für Ein-/Mehrzahl und die Fälle 0/nicht lokal); nach dem HStack (ca. Z. 93) `Text("Gilt nur für dieses Projekt.").font(.caption2).foregroundStyle(.tertiary)`; `.help(…)` am Chip; :123 Menütext.
  3. `ItemInspectorView.swift:103, 107`: Beschriftungen und `.help`; Name der Design-KI über `store.organization.cli.effectiveDesign.label`.
- **Tests & Abnahme:** `grep -n 'refs/relaybox\|Git-Sync\|Branch:\|autark\|[Ss]plitten\|Story' App/Mac/*.swift` ohne Treffer in Anzeigetexten (nach RB-92); Fensterbild des Bretts mit einer geänderten Datei zeigt „· 1 geändert“; Fensterbild des Popovers und des Inspektors bei 340 pt (Knöpfe nicht abgeschnitten).
- **Risiken / Abhängigkeiten:** Bei 0 bewusst nicht „alles gesichert“ – `dirtyCount` zählt nur nicht festgehaltene Dateien; noch nicht übertragene Commits wären sonst fälschlich „gesichert“. Der Branch-Name bleibt unübersetzt. Die Texte des „Neu“-Blatts ändert RB-92, die der Einstellungen (Reiter, Picker „… Feature-Split“, „… Assets“) RB-130 – das `grep` oben deckt sie nicht ab. Wortwahl wie RB-51/RB-82.

### RB-104 · Erkannte Sync-Ordner als anklickbare Vorschläge – auch bei der Ersteinrichtung
- **Priorität:** P3
- **Bereich:** Mac-App
- **Problem:** Im Reiter „Pool & Ablage“ steht nur die Textzeile „Erkannte Sync-Ordner: OneDrive, kDrive, OneDrive, iCloud Drive“ – derselbe Dienst doppelt, ohne Pfad und ohne Funktion (`App/Mac/SettingsView.swift:74-78`, Bild `$BELEGE/gui-ux/einst2.png`). Im Willkommensbildschirm fehlt die Erkennung ganz (`App/Mac/ContentView.swift:290-305`). `detectSyncFolders()` läuft bei jedem Neuzeichnen der Einstellungen (`Sources/RelayboxCore/PoolMigration.swift:47-86`).
- **Ziel:** Willkommensbildschirm unter dem Erklärtext: „Gefunden auf diesem Mac:“ und je erkanntem Ordner ein Knopf „<Dienst> …“ (bei mehreren Ordnern desselben Dienstes „<Dienst> (<Ordnername>) …“). Der Knopf öffnet die Ordnerauswahl direkt in diesem Ordner; darunter „Anderen Ordner wählen …“ (bisher „Pool-Ordner wählen …“). Einstellungen: dieselben Knöpfe statt der Textzeile unter der Überschrift „Erkannte Sync-Ordner“; sie starten „Pool umziehen …“ in diesem Ordner.
- **Umsetzung:**
  1. `RelayboxStore.swift`: `let detectedSyncFolders = PoolMigration.detectSyncFolders()` einmal beim Start.
  2. Hilfsfunktion `label(for:)`: Dienstname, bei Duplikaten mit `(URL(fileURLWithPath: path).lastPathComponent)`.
  3. `ContentView.swift`, `setupView` (290-305) und `pickPoolFolder` (322-331): Parameter `startingAt: String?` → `panel.directoryURL`; Knöpfe wie im Ziel.
  4. `SettingsView.swift:74-78`: Textzeile durch `ForEach(store.detectedSyncFolders)`-Knöpfe ersetzen; `pickFolder` um `startingAt` erweitern.
- **Tests & Abnahme:** `PoolAndSyncTests`: `detectSyncFolders(home:)` mit Temp-Home, das `kDrive`, `OneDrive` und `Library/CloudStorage/OneDrive-Firma` enthält → drei Einträge, zwei mit Dienst „OneDrive“ und verschiedenen Pfaden. Fensterbild Einstellungen; Willkommensbildschirm nur mit umgeleitetem Home/Konfiguration ansehen und dort nichts wählen.
- **Risiken / Abhängigkeiten:** Passt zu RB-61 (CLI nennt denselben erkannten Ordner).

### RB-105 · Leeres Brett und Filter ohne Treffer erklären sich
- **Priorität:** P3
- **Bereich:** Mac-App
- **Problem:** Ein Projekt ohne Vorhaben zeigt drei leere Rahmen „IDEEN 0 / BAUEN 0 / FERTIG 0“ ohne Hinweis, wie es losgeht; dasselbe Bild entsteht, wenn Filter oder „Nur Bugs“ nichts finden (`App/Mac/BoardView.swift:261-293`, Liste 207-210). Bild: `$BELEGE/gui-ux/nichtlokal.png`.
- **Ziel:** Projekt ohne Vorhaben (kein Filter): Leerzustand mit Symbol `lightbulb`, Titel „Noch keine Vorhaben“, Text „Halte die erste Idee fest – oder lass dir von der KI welche vorschlagen.“, Knöpfe „Neue Idee“ (hervorgehoben) und „Ideen vorschlagen“. Filter/„Nur Bugs“ ohne Treffer: Titel „Kein Treffer“, Text „Für „<Suchtext>“ gibt es in <Projekt> kein Vorhaben.“ bzw. nur „Nur Bugs“: „In <Projekt> gibt es keine Bugs.“, Knopf „Filter zurücksetzen“. Einzelne leere Spalte bei sonst gefülltem Brett: grauer Text – Ideen: „Keine offenen Ideen“, Bauen: „Gerade wird nichts gebaut“, Fertig: „Noch nichts fertig“.
- **Umsetzung:**
  1. `BoardView.swift` nach der Filterleiste (ca. Z. 206): `let all = store.items(of: project.name)`; `if all.isEmpty { ContentUnavailableView { Label("Noch keine Vorhaben", systemImage: "lightbulb") } description: { … } actions: { Button("Neue Idee") { openCreate(.idea) }.buttonStyle(.borderedProminent); Button("Ideen vorschlagen") { store.runRB(project: project, args: ["vorschlagen"]) } } } else if filteredItems.isEmpty { … Button("Filter zurücksetzen") { search = ""; onlyBugs = false } } else { bisheriger Inhalt }`.
  2. `stageColumn` (280-287): `if list.isEmpty { Text(…).font(.caption).foregroundStyle(.tertiary).frame(maxWidth: .infinity).padding(.top, 12) }`.
- **Tests & Abnahme:** Fensterbilder: Projekt ohne Vorhaben; Brett mit leerer Spalte „Bauen“; Filter ohne Treffer.
- **Risiken / Abhängigkeiten:** „Ideen vorschlagen“ startet eine KI-Sitzung im Terminal – nur auf Klick. Bei nicht lokalem Projekt ist der Knopf deaktiviert (RB-84).

### RB-106 · Alle „Mit KI bearbeiten“-Knöpfe wählen die KI nach derselben Regel
- **Priorität:** P3
- **Bereich:** Mac-App
- **Problem:** Kopfzeile und Inspektor wählen die Standard-KI nur, wenn sie installiert ist, sonst die erste installierte (`App/Mac/BoardView.swift:46-47, 108-110`; `App/Mac/ItemInspectorView.swift:77-78, 89-92`). Der Terminal-Knopf auf jeder Karte nimmt ungeprüft `store.organization.cli.develop` (`BoardView.swift:337-339`) – auf einem Mac ohne diese KI öffnet sich ein Terminal mit Fehlermeldung. `AIRunner.installedDrives()` (Dateisuche, `Sources/RelayboxCore/AIRunner.swift:25-45`) läuft bei jedem Neuzeichnen von Brett und Inspektor.
- **Ziel:** Eine Stelle entscheidet: `store.installedDrives` (beim Start und bei jedem „Neu einlesen“ ermittelt) und `store.preferredDrive` = eingestellte KI, wenn installiert; sonst die erste installierte; ist gar keine gefunden, die eingestellte. Alle drei Start-Knöpfe nutzen `preferredDrive`. Tooltip des Karten-Knopfs: „Mit <KI-Name> bearbeiten (<V-Nr>)“. Findet die App keine KI, bleiben die Knöpfe aktiv und das Menü listet weiter alle KIs, mit grauer Zeile darunter: „Auf diesem Mac nicht gefunden – das Terminal meldet es, falls sie fehlt“.
- **Umsetzung:**
  1. `RelayboxStore.swift`: `var installedDrives: [DriveKind] = []`, in `reload()` per `Task.detached { AIRunner.installedDrives() }` füllen; `var preferredDrive: DriveKind { installedDrives.contains(organization.cli.develop) ? organization.cli.develop : (installedDrives.first ?? organization.cli.develop) }`.
  2. `BoardView.swift:46-48, 102-113, 337-341` und `ItemInspectorView.swift:77-93`: lokale Berechnung entfernen, Store-Werte nutzen; Tooltip; graue Menüzeile bei leerem Fund.
  3. Kern: `AIRunner.installedDrives(searchPaths:)` mit injizierbaren Ordnern (Vorgabe = heutige Liste), damit es testbar ist.
- **Tests & Abnahme:** `RelayboxCoreTests`: leerer Ordner → `[]`; Ordner mit ausführbarer Datei `codex` → `[.codex]`. Fensterbild: Tooltip des Karten-Knopfs nennt die KI.
- **Risiken / Abhängigkeiten:** Knöpfe bewusst nicht deaktivieren: Die App sieht nur den Suchpfad von launchd plus feste Ordner; im Terminal findet `rb` eine KI ggf. trotzdem. Gleiche Zeilen wie RB-99, RB-102.

### RB-107 · „Bild erzeugen …“ im Menü „Aktionen“ der App
- **Priorität:** P3
- **Bereich:** Mac-App
- **Problem:** Die CLI kann `rb bild "Beschreibung" [--mit codex|agy]` (`Sources/rb/RBMain.swift:159-163`); in der App gibt es dafür keinen Zugang – das Menü „Aktionen“ kennt nur Ideen vorschlagen, Prüfen, Prüfen & übernehmen, Veröffentlichen (`App/Mac/BoardView.swift:115-131`). Regel „die App spiegelt die CLI“.
- **Ziel:** Menü „Aktionen“ erhält nach „Ideen vorschlagen“ den Punkt „Bild erzeugen …“ (Symbol `photo`). Er öffnet ein Blatt: Titel „Bild erzeugen · <Projekt>“, Feld „Was soll das Bild zeigen?“, Hinweis klein grau: „Bilder erzeugt nur <Name der Design-KI> (GPT oder Gemini), nie Claude. Öffnet das Terminal.“, Knöpfe „Abbrechen“ (Esc) / „Erzeugen“ (Return, gesperrt bei leerem Text oder wenn der Text mit „-“ beginnt). „Erzeugen“ startet `rb -p <Projekt> bild <Text>` im Terminal.
- **Umsetzung:**
  1. `BoardView.swift`: `@State private var showAssetSheet = false`, `@State private var assetText = ""`; Menüpunkt nach Z. 118; `.sheet(isPresented: $showAssetSheet)` mit den Texten und `.cancelAction`/`.defaultAction`; Aktion `store.runRB(project: project, args: ["bild", assetText])` (ein Argument – `runRB` quotet jedes Argument einzeln). Name der Design-KI: `store.organization.cli.effectiveDesign.label`.
- **Tests & Abnahme:** Fensterbild des Blatts. Handprobe auf dem Test-Pool mit Attrappen-CLI: das Terminal zeigt `rb -p <Projekt> bild '<Text>'`. Die Regel „Design/Assets nie Claude“ bleibt im Kern (`effectiveDesign`) – kein eigener Code in der App.
- **Risiken / Abhängigkeiten:** Die Umbenennung der Inspektor-Knöpfe steht in RB-103. Bei nicht lokalem Projekt ist das Menü deaktiviert (RB-84).

### RB-125 · Mac-App liest den Pool im Hintergrund und zeigt „Lade Pool …“
- **Priorität:** P2
- **Bereich:** Mac-App
- **Problem:** Die App liest den gesamten Pool auf dem Haupt-Thread: `reloadPool()` lädt Projektliste, `organize.json` und **jedes Vorhaben jedes Projekts** synchron (`App/Mac/RelayboxStore.swift:72-92`), ausgelöst beim Start, nach jeder Änderung und bei jedem Aktivieren des Fensters (`:55-62`, `didBecomeActiveNotification`); der Kommentar „nothing here blocks the window“ (`:65`) stimmt nur für den Git-Teil. Auch „Pool umziehen …“ kopiert synchron (`:132-141`). Beleg (Test-Pool mit 30 000 Vorhaben-Dateien, `$BELEGE/luecken/g3/sample-start.txt`): `sample` über 4 s zeigt den Haupt-Thread in allen 2556 Proben in `RelayboxStore.init() → reloadPool() → TaskPool.loadItems(project:) → Data.init(contentsOf:)`; das Fenster erscheint erst nach 3,8 s (Dateien bereits im Zwischenspeicher – `rb status` brauchte beim ersten Lesen desselben Pools 52,6 s). Liefert der Sync-Ordner Dateien erst bei Bedarf (bekannter Punkt: iCloud Drive auf einem frisch verbundenen Mac), steht in dieser Zeit die ganze App mit Warte-Cursor – beim Start ohne Fenster.
- **Ziel:** Das Fenster erscheint sofort. Solange der erste Stand geladen wird, steht im Detailbereich mittig ein Fortschrittsrad mit „Lade Pool …“; dauert es länger als 3 Sekunden, darunter klein: „Der Sync-Ordner lädt Dateien vielleicht erst herunter (z. B. iCloud Drive auf einem frisch verbundenen Mac).“ Späteres Neu-Einlesen (Aktivieren des Fensters, „Neu einlesen“, nach „Stand holen/sichern“) läuft im Hintergrund; die bisherigen Daten bleiben sichtbar, und nur wenn es länger als 1 Sekunde dauert, zeigt die Symbolleiste „Lese Pool …“ mit kleinem Rad. Nach einer eigenen Änderung (Vorhaben anlegen, verschieben, löschen …) wird nur das betroffene Projekt neu gelesen. „Pool umziehen …“ zeigt „Ziehe Pool um …“ und blockiert das Fenster nicht.
- **Umsetzung:**
  1. `RelayboxStore.swift`: `struct PoolSnapshot: Sendable { projects, organization, inboxItems, itemsByProject, isLegacyPool }` und `nonisolated static func readPool(_ cfg: RelayboxConfig) -> PoolSnapshot` (der heutige Inhalt von `reloadPool`, ohne Zugriff auf `self`).
  2. `var isLoadingPool = false`, `var poolLoadedOnce = false`, `private var poolGeneration = 0`. `reload()`: `config = RelayboxConfig.load()`; ohne Konfiguration die Listen **und** `isLegacyPool`/`organization` zurücksetzen (heute bleiben die zwei stehen, `:74-79`); sonst Generation erhöhen, `isLoadingPool = true`, `Task { let snap = await Task.detached { Self.readPool(cfg) }.value; guard gen == poolGeneration else { return }; anwenden; isLoadingPool = false; poolLoadedOnce = true; refreshGitStatus() }`.
  3. `func reloadItems(of project: String?)` (synchron, liest nur `loadItems(project:)` dieses Projekts bzw. des Eingangs und – wo die Änderung sie betraf – `loadOrganization()`); alle Aufrufe von `reloadPool()` nach einer einzelnen Änderung (`createItem`, `mutateItem`, `mutateItems`, `discardItems`, `assignInboxItem`, `attachClipboardScreenshot`, `persistOrganization`, `removeProject`) darauf umstellen. `addProject`/`removeProject` lesen zusätzlich `loadProjects()`.
  4. `ContentView.swift`: vor den bisherigen Zweigen `if store.config != nil && !store.poolLoadedOnce { VStack { ProgressView("Lade Pool …"); if zeigeHinweis { Text(…).font(.caption).foregroundStyle(.secondary) } } }` (`zeigeHinweis` über `.task { try? await Task.sleep(for: .seconds(3)); zeigeHinweis = true }`); Symbolleisten-Anzeige „Lese Pool …“ neben `busyMessage`, verzögert um 1 s.
  5. `movePool(to:)`: `busyMessage = "Ziehe Pool um …"`, Kopie in `Task.detached`, Ergebnis wie bisher (bzw. als `ActionResult` nach RB-86).
- **Tests & Abnahme:** Kein App-Testziel. Abnahme mit dem 30 000-Dateien-Pool (Erzeugung siehe RB-121): Fenster erscheint in unter 1 s mit „Lade Pool …“ (Fensterbild über `scripts/fensterbild.sh --pool <großer Pool> --warten 0`), danach das Brett; `sample <PID> 3` direkt nach dem Start zeigt `TaskPool.loadItems` **nicht** im Haupt-Thread („com.apple.main-thread“), sondern in einem Hintergrund-Thread. Mit dem normalen Test-Pool: Vorhaben anlegen, in den Inspektor wechseln, Stufe ändern – alles wie bisher (Fensterbilder vorher/nachher gleich). Mac-App-Build grün.
- **Risiken / Abhängigkeiten:** Zwischen einer Änderung auf einem anderen Rechner und der Anzeige liegt jetzt ein Hintergrund-Lauf; der Generationszähler verhindert, dass ein alter Lauf einen neueren überschreibt. Schreibzugriffe aus dem Hintergrund-Task von `syncProjects` (`renumberDuplicates`, `:445-452`) bleiben, wie sie sind. Verträgt sich mit RB-22 (kein Schreiben aus dem Zwischenstand) und RB-8 (Zähler unlesbarer Dateien gehört in den Schnappschuss). Nach RB-124 (Bilder). Der Hinweistext nennt iCloud nur als Beispiel – im echten iCloud nicht nachgestellt.

### RB-126 · Archiv: Zeilen bleiben bei schmalem Fenster lesbar
- **Priorität:** P2
- **Bereich:** Mac-App
- **Problem:** Eine Archiv-Zeile ist ein einziger `HStack` aus Symbol, Textspalte, `Spacer`, Link, Ordner-Knopf und bis zu zwei Text-Knöpfen (`App/Mac/ArchiveView.swift:86-151`); die Knöpfe behalten ihre Breite, die Textspalte bekommt den Rest. Beleg (Mindestgröße 880 × 560, Archiv mit `gh`-Attrappe, Bild `$BELEGE/luecken/g2/archiv-880.png`): bei einem Projekt mit langem Namen und liegengebliebenem Ordner bricht der Name über sechs Zeilen („kochbuch- / app-mit- / einem- / …“), die Plaketten brechen **mitten im Wort** um („pri- / vat“, „war / öf- / fentli / ch“, „Ord- / ner / liegt / noch / auf / diese / m / Rech- / ner“). Schon eine normale Zeile mit „Fertig archivieren …“ bricht ihre Plaketten zweizeilig („0 offene / Vorhaben“, „Archivieren / nicht / abgeschlossen“). Bei 1100 pt Breite passt es (`archiv-voll.png`).
- **Ziel:** Passt alles nebeneinander, bleibt die Zeile wie heute. Wird es eng, rutschen die Knöpfe unter den Text (rechtsbündig), statt den Text zusammenzudrücken. Der Name bricht höchstens auf zwei Zeilen um; die Repo-Adresse daneben bleibt einzeilig und wird in der Mitte gekürzt („beispiel-verein…/kochbuch…-2019“); jede Plakette bleibt einzeilig, die Plaketten-Reihe bricht als Ganzes zwischen Plaketten um.
- **Umsetzung:**
  1. `ArchiveView.row`: die Zeile in `ViewThatFits(in: .horizontal)` mit zwei Fassungen: (a) wie heute: `HStack { Symbol; Textspalte; Spacer; Aktionen }`; (b) `HStack(alignment: .top) { Symbol; VStack(alignment: .leading) { Textspalte; HStack { Spacer; Aktionen } } }`. Textspalte und Aktionen als eigene `@ViewBuilder`-Funktionen (`info(_:)`, `actions(_:)`), damit beide Fassungen dieselben Teile nutzen.
  2. `info`: `Text(entry.name).lineLimit(2)`; `Text(entry.slug.full).lineLimit(1).truncationMode(.middle)`; in Fassung (a) die Textspalte mit `.fixedSize(horizontal: true, vertical: false)` nur für die Plaketten-Reihe – so „passt“ (a) nur, wenn die Plaketten einzeilig Platz haben.
  3. `badge`: `.lineLimit(1).fixedSize()`. Plaketten-Reihe: `ViewThatFits(in: .horizontal) { HStack(spacing: 6) { Plaketten }; VStack(alignment: .leading, spacing: 4) { Plaketten } }`.
  4. `actions`: alle Knöpfe mit `.fixedSize()`.
- **Tests & Abnahme:** Bilder mit `RELAYBOX_DEBUG_AUSWAHL=archiv scripts/fensterbild.sh … --gh-attrappe ok` (RB-124) bei `RELAYBOX_DEBUG_GROESSE=880x560` und bei 1100 × 700: in keinem Bild ist ein Wort innerhalb einer Plakette getrennt; der lange Name hat höchstens zwei Zeilen; bei 880 pt stehen die Knöpfe der langen Zeile unter dem Text; bei 1100 pt sieht die Liste aus wie in `archiv-voll.png`.
- **Risiken / Abhängigkeiten:** Gleiche Datei wie RB-95, RB-99, RB-101 (Plaketten-Farben), RB-127, RB-128 – nacheinander umsetzen. Nach RB-124.

### RB-127 · Archiv: GitHub-Hinweis untereinander, in App-Worten und mit „Im Terminal anmelden“
- **Priorität:** P2
- **Bereich:** Mac-App
- **Problem:** Kann GitHub nicht gefragt werden, zeigt das Archiv ein Band, in dem Meldung und Hinweis **nebeneinander** in zwei Spalten umbrechen (`App/Mac/ArchiveView.swift:34-45`). Der Hinweis ist der Terminal-Text: `ArchiveError.appHint` fällt auf `hint` zurück, wenn keiner angegeben ist (`Sources/RelayboxCore/GitHubCLI.swift:281-285`), und die `gh`-Fehler geben keinen an (`readinessProblem` :183-198, `repoState` :200-206, `listArchived` :229-232). Belege (Attrappe, 880 pt): „gh ist nicht bei GitHub angemeldet.  Im Terminal gh auth login ausführen, dann nochmal.“ (`$BELEGE/luecken/g2/archiv-nicht-angemeldet.png`); bei Netzfehler links vierzeilig „Die archivierten Repos ließen sich nicht von GitHub holen (error connecting to api.github.com: check your internet connection or https://githubstatus.com).“ und rechts daneben „Netz und Anmeldung (gh auth status) prüfen.“ (`archiv-netzfehler.png`). Das widerspricht der Regel in `AGENTS.md` („`appHint` … für die App (ohne `rb`-/`git`-Befehle)“) und „Fehler … bieten Reparieren an“.
- **Ziel:** Das Band zeigt links untereinander die Meldung (kräftig) und darunter den Hinweis (grau), beide umbrechend; rechts, wo es etwas zu tun gibt, einen Knopf. Texte in der App:
  - `gh` fehlt: „Für das Archiv braucht Relaybox das kostenlose Programm „GitHub CLI“ (gh) – es fehlt auf diesem Mac.“ / „Installiere es von cli.github.com und melde dich dort einmal bei GitHub an. Danach „Neu laden“.“ – Knopf „Zur Anleitung“ (öffnet https://cli.github.com).
  - nicht angemeldet: „Die GitHub CLI (gh) ist auf diesem Mac nicht bei GitHub angemeldet.“ / „Die Anmeldung läuft im Terminal und fragt dich Schritt für Schritt. Danach „Neu laden“.“ – Knopf „Im Terminal anmelden“ (startet `gh auth login --hostname github.com` im Terminal).
  - GitHub nicht erreichbar / Liste nicht lesbar: „GitHub war nicht erreichbar – das Archiv zeigt nur, was im Pool vermerkt ist.“ / „Internetverbindung prüfen, dann „Neu laden“.“ – kein Knopf; der englische Text von `gh` erscheint in der App nicht.
  Die Terminal-Texte (`hint`, `rb archiv`) bleiben unverändert.
- **Umsetzung:**
  1. `Sources/RelayboxCore/GitHubCLI.swift`, `ArchiveError`: neues Feld `public let kind: Kind` (`public enum Kind: Sendable, Equatable { case other, ghMissing, ghNotLoggedIn, githubUnreachable }`, Vorgabe `.other`) und optional `appMessage: String?` (Vorgabe nil → `message`). `readinessProblem()` und `listArchived(owner:)` setzen `kind`, `appMessage` und `appHint` mit den Texten aus dem Ziel; `repoState` bekommt `appHint: "Adresse prüfen und ob dein GitHub-Konto Zugriff hat."`. `nothingChanged` reicht die neuen Felder durch.
  2. Per `grep -n 'hint:' Sources/RelayboxCore/*.swift` jede `ArchiveError`-Stelle prüfen: enthält `hint` einen Befehl (`gh `, `rb `, `git `) und fehlt `appHint`, einen App-Satz ohne Befehl ergänzen.
  3. `App/Mac/ArchiveView.swift:34-45`: `HStack(alignment: .top) { Image(systemName: "exclamationmark.triangle.fill"); VStack(alignment: .leading, spacing: 2) { Text(problem.appMessage ?? problem.message).fontWeight(.medium); Text(problem.appHint).foregroundStyle(.secondary) }.fixedSize(horizontal: false, vertical: true); Spacer(); Knopf je nach `problem.kind` }`.
  4. `RelayboxStore`: `func runInTerminal(_ command: String)` – der Terminal-Start aus `runRB` ohne `rb`-Teil (nutzt `TerminalLaunch` aus RB-120); „Im Terminal anmelden“ ruft `runInTerminal("gh auth login --hostname github.com")`.
  5. Die Fehlerdialoge der App (`syncReport` bei Archivieren/Wieder aktivieren, `RelayboxStore.swift:254, 287, 322`) zeigen `appMessage ?? message`.
- **Tests & Abnahme:** `ProjectArchiveTests` (mit `FakeGitHub`): `GitHubCLI(isInstalled: false) …readinessProblem()` → `kind == .ghMissing`; Attrappe mit fehlgeschlagenem `auth status` → `.ghNotLoggedIn`; fehlgeschlagenes `repo list` → `.githubUnreachable`; für alle drei: `appHint` und `appMessage` enthalten weder „gh auth“, „brew“, „rb “ noch „git “; `message`/`hint` unverändert (bestehende wörtliche Vergleiche bleiben grün). Bilder (RB-124): `--gh-attrappe nicht-angemeldet` und `netzfehler` bei 880 pt – Meldung und Hinweis untereinander, Knopf rechts, kein englischer Satz.
- **Risiken / Abhängigkeiten:** „Im Terminal anmelden“ startet ein fremdes Programm im Terminal – wie „KI starten“; der Befehl ist fest, nichts aus dem Pool fließt ein. Nach RB-120 und RB-124; gleiche Datei wie RB-126.

### RB-128 · Archiv: Datum in deutscher Schreibweise
- **Priorität:** P3
- **Bereich:** Mac-App
- **Problem:** Das Archiv formatiert Daten mit einem `DateFormatter` ohne feste Sprache (`App/Mac/ArchiveView.swift:10-15`, `dateStyle = .medium`); er folgt der Systemsprache, die Oberfläche ist aber immer deutsch. Beleg (Mac mit englischer Systemsprache und deutscher Region, Bild `$BELEGE/luecken/g2/archiv-voll.png`): „Archiviert am 2. Nov 2026 auf <Rechner>“, „Zuletzt geändert am 1. May 2019“. `rb archiv` schreibt dieselben Daten als „02.11.2026“.
- **Ziel:** Daten im Archiv lauten unabhängig von der Systemsprache „2. November 2026“ bzw. „1. Mai 2019“.
- **Umsetzung:**
  1. `ArchiveView.dateFormat`: `df.locale = Locale(identifier: "de_DE")`, `df.dateFormat = "d. MMMM yyyy"` (statt `dateStyle`/`timeStyle`).
  2. Führt RB-94 (Inspektor-Verlauf) einen eigenen Datumsformatierer ein, beide an einer Stelle zusammenlegen (eine `static let` in einer gemeinsamen Datei) und dort dieselbe Sprache setzen.
- **Tests & Abnahme:** Fensterbild des Archivs (RB-124, `--gh-attrappe ok`) auf einem Mac mit englischer Systemsprache: „Zuletzt geändert am 1. Mai 2019“. `grep -n 'DateFormatter()' App/Mac/*.swift`: jeder Formatierer für Anzeigetexte setzt `locale`.
- **Risiken / Abhängigkeiten:** Keine. Gleiche Datei wie RB-126/RB-127.

### RB-129 · Einstellungen › „Dieser Rechner“: Name und Projekte-Ordner in der App ändern
- **Priorität:** P2
- **Bereich:** Mac-App
- **Problem:** Die Einstellungen zeigen den Rechnernamen nur an (`App/Mac/SettingsView.swift:82`: `LabeledContent("Rechnername") { Text(…) }`), den Projekte-Ordner (`PROJECTS=`, Standard `~/Developer`) gar nicht. Beides lässt sich in der App nicht ändern; `RelayboxStore.setPool` reicht nie einen Projekte-Ordner durch (`App/Mac/RelayboxStore.swift:122-130`). RB-59 macht den Projekte-Ordner nur für `rb` einstellbar („Die Mac-App hat dieselbe Lücke“), RB-122 den Namen nur für `rb`. Wer seine Projekte nicht unter `~/Developer` hat, bekommt in der App Projekte anderer Rechner als „liegt nicht vor“ und holt sie an den falschen Ort – ohne Stelle, an der sich das richten ließe. Gleichlauf App/CLI fehlt.
- **Ziel:** Reiter „Pool & Rechner“ (bisher „Pool & Ablage“, siehe RB-130), Abschnitt „Dieser Rechner“:
  - Zeile „Name“: Textfeld mit dem aktuellen Namen und Knopf „Ändern“ (aktiv, sobald der Text abweicht und nicht leer ist). Darunter klein: „Unter diesem Namen sichert „Stand sichern“ deine Arbeit. Jeder Rechner braucht einen eigenen Namen.“ Ergebnis an Ort und Stelle (Zeile wie in RB-86): „Dieser Mac heißt jetzt „<neu>“. <n> gesicherte Stände wurden auf den neuen Namen übertragen.“ / „Unter dem Namen „<neu>“ liegen schon gesicherte Stände (Projekt <P>) – heißt ein anderer Rechner so? Bitte einen anderen Namen wählen. Es wurde nichts geändert.“ / je nicht erreichbarem Projekt: „<P>: Server nicht erreichbar – der Stand bleibt unter „<alt>“ liegen.“
  - Zeile „Projekte-Ordner“: Pfad (mit `~` gekürzt, auswählbar) und Knopf „Ändern …“ (Ordnerauswahl, „Ordner wählen“). Darunter klein: „Hier liegen deine Projekte auf diesem Mac; hierhin holt Relaybox Projekte von anderen Rechnern.“ Ergebnis: „Projekte-Ordner: <Pfad>“.
  - Ist der Wert für diesen Start von außen vorgegeben (`RELAYBOX_PROJECTS` gesetzt), ist der Knopf gesperrt, Text: „Für diesen Start von außen vorgegeben.“
  Der Abschnitt „Updates“ steht darunter für sich (Version, Update-Knopf).
- **Umsetzung:**
  1. `RelayboxStore.swift`: `func renameMachine(to name: String) async -> ActionResult` – `busyMessage = "Benenne Rechner um …"`, im Hintergrund `MachineRename.run(config:projects:newName:)` (Kern, RB-122), danach `reload()`; Texte aus dem `Report` wie im Ziel (ohne Terminal-Befehle). `func setProjectsFolder(_ path: String) -> ActionResult` – Konfiguration laden, `projectsDir` setzen, `save()`, `reload()`.
  2. `SettingsView.swift`: Abschnitt „Dieser Rechner & Updates“ (81-90) teilen in `Section("Dieser Rechner")` (Textfeld `@State private var machineDraft`, beim Erscheinen und nach Erfolg mit dem aktuellen Namen füllen; Knopf; Ordner-Zeile mit `pickFolder`) und `Section("Updates")`.
  3. Ergebniszeilen mit `ActionResult` aus RB-86 (falls dort noch nicht vorhanden: dieselbe kleine Struktur hier anlegen).
- **Tests & Abnahme:** Kernlogik ist in RB-122 getestet. Fensterbild (RB-124): `RELAYBOX_DEBUG_BLATT=einstellungen-pool scripts/fensterbild.sh … --fenster Einstellungen` zeigt beide Zeilen mit den Erklärtexten. Handprobe nur mit umgeleiteter Konfiguration (`RELAYBOX_CONFIG`, RB-29): Name ändern → Ergebniszeile, Datei enthält `MACHINE="<neu>"`; Ordner ändern → Datei enthält den neuen `PROJECTS=`-Wert, die Projektzeilen der Seitenleiste zeigen den neuen Zustand.
- **Risiken / Abhängigkeiten:** Nach RB-122 (Kern), RB-29, RB-86 und RB-124; sinnvoll nach RB-59 (gleiche Bedeutung des Ordners in `rb`). Nie gegen die echte Konfiguration ausprobieren. Der Ordner-Wechsel verschiebt keine Projekte – der Erklärtext sagt nur, wo gesucht wird.

### RB-130 · Einstellungen: Beschriftungen in Alltagssprache und mit denselben Rollenwörtern wie `rb antriebe`
- **Priorität:** P2
- **Bereich:** Mac-App
- **Problem:** Die Einstellungen sprechen eine andere Sprache als der Rest: Reiter „KI & CLI (rb)“ und „Pool & Ablage“ (`App/Mac/SettingsView.swift:59, 93`), Picker „Standard-Antrieb (Entwickeln)“ (:23), „Planen & Feature-Split“ (:30), „Zweit-KI-Prüfung (anderer Hersteller)“ (:38), „Design & Assets (nur GPT / Gemini)“ (:45), Schalter „Bei grüner Zweitprüfung automatisch abschließen“ (:52). RB-103 ersetzt „Splitten“ und „autark“ im Hauptfenster, nennt die Einstellungen aber nicht (sein Abnahme-`grep` findet „Feature-Split“ nicht); RB-53 führt für `rb antriebe` die Rollenwörter bauen/planen/pruefen/design mit eigenen Erklärtexten ein. App und Terminal benennen dieselben vier Einstellungen damit verschieden.
- **Ziel:** Genaue Texte:
  - Reiter: „KI & Terminal“ und „Pool & Rechner“.
  - Abschnitt „Welche KI macht was?“ (statt „KI-Rollen & Regeln“), darunter klein: „Im Terminal stellt `rb antriebe` dasselbe ein (bauen, planen, pruefen, design).“
  - Picker: „Bauen (Standard-KI zum Entwickeln)“, „Planen & Aufteilen“, „Prüfen (Zweit-KI, immer anderer Hersteller)“, „Design & Bilder (nur GPT oder Gemini)“.
  - Schalter: „Nach bestandener Prüfung automatisch als Fertig markieren“.
  Die Erklärspalte von `rb antriebe` (RB-53) verwendet dieselben Worte.
- **Umsetzung:**
  1. `SettingsView.swift`: die sieben Zeichenketten ersetzen (59, 93, 22, 23, 30, 38, 45, 52) und unter dem Abschnittstitel den kleinen grauen Satz aus dem Ziel (`.font(.caption).foregroundStyle(.secondary)`).
  2. Alle Stellen nachziehen, die den alten Reiternamen nennen: `README.md:20-22` (bzw. der Text aus RB-111), RB-86-Texte, Kommentare in `SettingsView.swift:11, 61`.
  3. `Sources/rb/WorkflowCommands.swift`, Übersicht von `rb antriebe` (nach RB-53): Erklärtexte „Standard-KI zum Entwickeln“, „Planen & Aufteilen“, „Zweit-KI, immer anderer Hersteller als „bauen““, „Design & Bilder, nur codex oder agy“, „Nach bestandener Prüfung automatisch als Fertig markieren“.
- **Tests & Abnahme:** `grep -n 'Feature-Split\|Assets\|CLI (rb)\|Ablage\|grüner\|Standard-Antrieb' App/Mac/*.swift README.md` ohne Treffer in Anzeigetexten; `rb antriebe` zeigt die fünf Erklärtexte. Fensterbilder beider Reiter (RB-124: `RELAYBOX_DEBUG_BLATT=einstellungen-ki` bzw. `-pool`, `--fenster Einstellungen`): kein Text abgeschnitten bei 560 pt Breite.
- **Risiken / Abhängigkeiten:** Karten RB-19, RB-21, RB-22 und RB-86 nennen die Picker noch mit den alten Titeln – gemeint sind dieselben Picker in derselben Reihenfolge. „Antriebe“ bleibt der Name des Befehls. Nach RB-53 (sonst Schritt 3 an der alten Übersicht vornehmen) und RB-124.

### RB-131 · Update-Suche: Ergebnis sichtbar, Abfrage beim Start abschaltbar und nie im Testlauf
- **Priorität:** P3
- **Bereich:** Mac-App
- **Problem:** (1) `RelayboxStore.init` fragt bei **jedem** Start api.github.com (`App/Mac/RelayboxStore.swift:57`, `GitHubUpdater.checkLatest`) – auch bei jedem Fensterbild-/Testlauf auf einem Test-Pool, ohne Schalter und ohne Erwähnung in der README. Die unangemeldete Abfrage ist auf 60 je Stunde und Anschluss begrenzt (Antwortkopf `x-ratelimit-limit: 60`). (2) Der Knopf „Auf GitHub nach Updates suchen“ (`App/Mac/SettingsView.swift:85`) zeigt nur dann etwas, wenn es ein Update gibt: „kein Update“ und „GitHub nicht erreichbar“ sehen gleich aus – nämlich nach gar nichts –, weil `checkLatest` in beiden Fällen nil liefert (`Sources/RelayboxCore/GitHubUpdater.swift:37-47`). RB-86 zählt diesen Knopf nicht auf.
- **Ziel:** Unter dem Knopf „Nach neuer Fassung suchen“ steht das Ergebnis (Zeile wie in RB-86): während der Abfrage „Suche …“ mit kleinem Rad; „Relaybox <Fassung> ist aktuell.“; „Neue Fassung <neu> verfügbar.“ mit Link „Zur Download-Seite“; „GitHub war nicht erreichbar – später nochmal versuchen.“ Darüber ein Schalter „Beim Start nach einer neuen Fassung suchen“ (Standard an), darunter klein: „Fragt dafür einmal bei GitHub nach – sonst nimmt Relaybox von sich aus keine Verbindung auf.“ Im Debug-Build und wenn `RELAYBOX_POOL` gesetzt ist (Testlauf), fragt die App beim Start nie.
- **Umsetzung:**
  1. `GitHubUpdater.swift`: `public enum CheckResult: Sendable, Equatable { case upToDate, available(ReleaseInfo), failed }` und `public static func check(currentVersion:repo:) async -> CheckResult` (Netz-/Dekodierfehler und Status ≠ 200 → `.failed`); `checkLatest` bleibt als dünne Hülle (`.available` → Info, sonst nil).
  2. `RelayboxStore.swift`: `var updateCheck: CheckResult?`, `var isCheckingUpdate = false`; `checkForUpdates()` setzt beide und weiterhin `availableUpdate`. In `init`: `Task { await checkForUpdates() }` nur, wenn `UserDefaults.standard.object(forKey: "checkUpdatesOnStart") as? Bool ?? true` gilt, `ProcessInfo.processInfo.environment["RELAYBOX_POOL"] == nil` ist und kein Debug-Build läuft (`#if !DEBUG`).
  3. `SettingsView.swift` (Abschnitt „Updates“, nach RB-129 eigener Abschnitt): `Toggle("Beim Start nach einer neuen Fassung suchen", isOn: $checkOnStart)` mit `@AppStorage("checkUpdatesOnStart") private var checkOnStart = true`; Knopftext „Nach neuer Fassung suchen“; Ergebniszeile aus `store.updateCheck`.
  4. `README.md` (Abschnitt aus RB-113): „Die Mac-App fragt beim Start einmal bei GitHub (api.github.com) nach der neuesten Fassung – abschaltbar unter Einstellungen › Pool & Rechner › Updates. `rb` fragt nur auf `rb update` hin.“ (letzter Satz nur mit RB-123).
- **Tests & Abnahme:** `RelayboxCoreTests`: Die Auswertung der Antwort als reine Funktion herausziehen (`static func evaluate(status: Int, data: Data, currentVersion: String) -> CheckResult`) und testen: Status 404 → `.failed`; gültige Antwort mit `tag_name` „v1.0.0“ bei Fassung 1.0.0 → `.upToDate`; „v1.1.0“ → `.available` mit `version == "1.1.0"`; kaputtes JSON → `.failed`. Fensterbild des Reiters (RB-124) mit Schalter und Erklärtext. Abnahme: Debug-Start mit `RELAYBOX_POOL` – kein Aufruf an api.github.com (z. B. mit `nettop -p <PID>` oder im Debugger belegen); Knopf ohne Netz zeigt „GitHub war nicht erreichbar …“.
- **Risiken / Abhängigkeiten:** Entscheidung des Planers (Nr. 19): Standard bleibt „an“ – wer nie in die Einstellungen sieht, soll von Fehlerbehebungen erfahren. Nach RB-41 liegt `check` wie `checkLatest` unter `#if canImport(Darwin)`. Der Update-Hinweis im Hauptfenster und in der Menüleiste bleibt unverändert. Nach RB-86, RB-119, RB-129.

### RB-132 · Menüleiste: „Relaybox-Fenster zeigen“ holt das Fenster immer nach vorn
- **Priorität:** P3
- **Bereich:** Mac-App
- **Problem:** Der erste Eintrag des Menüleisten-Menüs heißt „Fenster öffnen / ausblenden“ und tut je nach Lage zwei verschiedene Dinge (`App/Mac/RelayboxApp.swift:34-41`): Ist das Fenster irgendwo sichtbar (`win.isVisible`), wird es mit `orderOut` **ausgeblendet** – auch dann, wenn es nur hinter anderen Programmen liegt und man es gerade nach vorn holen wollte. Der Eintrag sagt vorher nicht, was passieren wird. (Aus dem Code; das Menü selbst lässt sich ohne Klick nicht aufnehmen. Nachgeprüft ist die Fenstersuche: Das Hauptfenster trägt wirklich die Kennung `main` – Auszug `id=main title=Relaybox`, `$BELEGE/luecken/g2/fenster-ids.txt`; daran liegt es nicht.)
- **Ziel:** Der Eintrag heißt „Relaybox-Fenster zeigen“ und zeigt das Hauptfenster immer: öffnet es, falls geschlossen, holt es nach vorn und aktiviert die App. Ausblenden bleibt bei den Systemwegen (⌘W, ⌘H).
- **Umsetzung:**
  1. `RelayboxApp.swift:34-41`: `Button("Relaybox-Fenster zeigen") { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }` – die Suche über `NSApp.windows` entfällt (`openWindow` holt ein bestehendes Einzelfenster nach vorn).
- **Tests & Abnahme:** Handprobe (vom Eigentümer zu bestätigen): Relaybox-Fenster hinter ein anderes Programm legen → Menüpunkt holt es nach vorn; Fenster mit ⌘W schließen → Menüpunkt öffnet es wieder; es entsteht nie ein zweites Hauptfenster. Mac-App-Build grün.
- **Risiken / Abhängigkeiten:** Wer den Eintrag bisher zum Ausblenden nutzte, nimmt ⌘W/⌘H. Gleiche Datei wie RB-93.

### RB-133 · Ohne Pool sind „Projekt“, „Kategorie“ und „Neu einlesen“ gesperrt
- **Priorität:** P3
- **Bereich:** Mac-App
- **Problem:** Im Willkommensbildschirm (noch kein Pool gewählt) sind unten in der Seitenleiste „+ Projekt“ und „Kategorie“ sowie in der Symbolleiste „Aktualisieren“ aktiv (Bild mit leerer, umgeleiteter Konfiguration: `$BELEGE/luecken/g2/willkommen.png`). Sie tun aber nichts: „+ Projekt“ öffnet die Ordnerauswahl und verwirft die Wahl kommentarlos (`RelayboxStore.addProject`: `guard let pool, let cfg = config else { return }`, `App/Mac/RelayboxStore.swift:143-144`); „Kategorie“ öffnet das Blatt, „Anlegen“ schließt es ohne Wirkung (`addCategory`: `guard …, let pool else { return }`, :177-179); ein auf die Seitenleiste gezogener Ordner verschwindet ebenso (`App/Mac/ContentView.swift:231-235`).
- **Ziel:** Solange kein Pool eingerichtet ist, sind „+ Projekt“, „Kategorie“ und „Neu einlesen“/„Aktualisieren“ gesperrt (Tooltip: „Erst einen Pool-Ordner wählen“); ein auf die Seitenleiste gezogener Ordner wird nicht angenommen.
- **Umsetzung:**
  1. `ContentView.swift`, `safeAreaInset` der Seitenleiste: beide Knöpfe `.disabled(store.config == nil).help(store.config == nil ? "Erst einen Pool-Ordner wählen" : …)`.
  2. Symbolleiste (134-139): `.disabled(store.config == nil)`.
  3. `.dropDestination`: `guard store.config != nil, let first = urls.first else { return false }`.
- **Tests & Abnahme:** Fensterbild des Willkommensbildschirms mit umgeleiteter, leerer Konfiguration (`RELAYBOX_CONFIG` auf eine leere Temp-Datei, RB-29; ohne `RELAYBOX_POOL`): die drei Knöpfe sind grau. Mit Pool sind sie wie bisher aktiv.
- **Risiken / Abhängigkeiten:** Gleiche Stellen wie RB-93 (Knopftext „Neu einlesen“) und RB-104 (Willkommensbildschirm). Nach RB-124/RB-29 für das Bild.

### RB-134 · KI-Sitzungen öffnen im gewählten Terminal-Programm
- **Priorität:** P3
- **Bereich:** Mac-App
- **Problem:** „KI starten“ und alle anderen Aktionen, die `rb` starten, öffnen immer Terminal.app: `tell application "Terminal"` ist fest (`App/Mac/RelayboxStore.swift:508-513`); der Ausweichweg über eine `.command`-Datei greift nur, wenn AppleScript scheitert. Wer ein anderes Terminal-Programm benutzt, landet trotzdem in Terminal.app. Beleg (Prüfrechner): Neben Terminal ist iTerm installiert und meldet sich für `.command`-Dateien an (`CFBundleTypeExtensions … "command"` in dessen `Info.plist`); Standard-Programm für `.command` ist Terminal.app (`NSWorkspace.urlForApplication(toOpen:)`, `$BELEGE/luecken/g10`).
- **Ziel:** Einstellungen › „KI & Terminal“, Abschnitt Terminal-Befehl: Auswahl „Sitzungen öffnen in“ mit „Terminal“ (Standard) und jedem weiteren installierten Programm, das `.command`-Dateien öffnen kann (Anzeigename des Programms). Bei „Terminal“ bleibt alles wie heute. Bei einem anderen Programm schreibt Relaybox die `.command`-Datei und öffnet sie mit genau diesem Programm. Ist das gewählte Programm nicht mehr da: zurück auf „Terminal“.
- **Umsetzung:**
  1. `RelayboxStore.swift`: `var terminalChoices: [(name: String, bundleID: String, url: URL)]` – einmal beim Start: eine leere Datei `…/relaybox-probe.command` im Temp-Ordner anlegen, `NSWorkspace.shared.urlsForApplications(toOpen:)` fragen, Datei löschen; Terminal.app (`com.apple.Terminal`) immer zuerst.
  2. `@AppStorage("terminalApp")` (Bundle-ID, Vorgabe `com.apple.Terminal`) in `SettingsView`; `Picker("Sitzungen öffnen in", …)`.
  3. `runRB` (und `runInTerminal` aus RB-127): Ist die Wahl `com.apple.Terminal`, der bisherige AppleScript-Weg; sonst `openCommandFile(cmd, with: appURL)` → `NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())`; scheitert das, weiter wie heute (Standard-Programm, dann Zwischenablage).
- **Tests & Abnahme:** Befehlsbildung und `.command`-Inhalt sind in RB-120 getestet. Handprobe (vom Eigentümer zu bestätigen, nur möglich mit einem zweiten Terminal-Programm): Programm wählen, „KI starten“ mit Attrappen-CLI auf dem Test-Pool → die Sitzung erscheint in diesem Programm im Projektordner. Ohne zweites Programm zeigt die Auswahl nur „Terminal“ (Fensterbild des Reiters).
- **Risiken / Abhängigkeiten:** Wie ein fremdes Programm eine `.command`-Datei ausführt (neues Fenster oder Reiter), bestimmt es selbst – nicht geprüft. Die Datei löscht sich beim Ausführen selbst (`rm -f "$0"`). Nach RB-120.

### RB-135 · „Stand holen“ und „Stand sichern“ lassen sich in der App abbrechen
- **Priorität:** P2
- **Bereich:** Mac-App
- **Problem:** Solange „Hole Stand …“ oder „Sichere Stand …“ läuft, sind Stand holen, Stand sichern und alle Archiv-Aktionen gesperrt (`busyMessage`, `App/Mac/RelayboxStore.swift:441-443, 467-472`; `App/Mac/RelayboxApp.swift:21, 24, 44, 46`). Bleibt ein git-Aufruf hängen (belegt in RB-117: Server nimmt an und antwortet nie – nach 45 s noch laufend), bleibt die Sperre bestehen; die App bietet kein Abbrechen, es hilft nur Beenden. Auch mit der Zeitgrenze aus RB-117 wären das bis zu 5 Minuten je Projekt.
- **Ziel:** Neben der Anzeige „Hole Stand …“/„Sichere Stand …“ in der Symbolleiste steht ein Knopf „Abbrechen“ (Symbol `xmark.circle`, Name und Tooltip „Abbrechen“). Ein Klick beendet den laufenden git-Aufruf und überspringt die restlichen Projekte. Meldung danach: „Abgebrochen – <n> von <m> Projekten bearbeitet.“; ein Ergebnisdialog erscheint nur für Projekte, die vor dem Abbruch ein Problem hatten.
- **Umsetzung:**
  1. `Sources/RelayboxCore/Shell.swift`: laufende Prozesse mit `cancelGroup` in einer von einem Schloss geschützten Liste führen; `run(…, cancelGroup: String? = nil)`; `public static func cancel(group: String)` ruft `terminate()` für alle laufenden Prozesse der Gruppe; `ShellResult` bekommt `public var cancelled = false`.
  2. `GitSync.runGit`: Netzaufrufe (`fetch`, `push`, `ls-remote`, `clone` – dieselbe Unterscheidung wie in RB-117) laufen mit `cancelGroup: "git-netz"`. `sync`/`park`: bei `cancelled` die Meldung „<Projekt>: abgebrochen.“ (ok = false; mit RB-24 `issue = .cancelled`).
  3. `RelayboxStore.swift`: `var canCancelBusy = false`, `private var cancelRequested = false`; `func cancelBusy() { cancelRequested = true; Shell.cancel(group: "git-netz") }`. `syncProjects`/`parkProjects` setzen `canCancelBusy = true` für ihre Dauer; die Schleife im Hintergrund-Task prüft vor jedem Projekt einen `Sendable`-Schalter (z. B. kleine Klasse mit Schloss) und hört auf, sobald er gesetzt ist.
  4. `ContentView.swift` (Symbolleiste, 112-119): hinter dem Text `if store.canCancelBusy { Button { store.cancelBusy() } label: { Label("Abbrechen", systemImage: "xmark.circle").labelStyle(.iconOnly) }.help("Abbrechen") }`.
  5. Abschluss: war abgebrochen, Toast „Abgebrochen – <n> von <m> Projekten bearbeitet.“ statt der Erfolgszeile; abgebrochene Projekte nicht in den Problem-Dialog.
- **Tests & Abnahme:** `ShellTests`: `Shell.run(executable: "/bin/sleep", arguments: ["30"], cancelGroup: "t")` in einer Hintergrund-Queue starten, nach 0,5 s `Shell.cancel(group: "t")` → kehrt in unter 3 s zurück, `cancelled == true`; ein Lauf ohne Gruppe bleibt unberührt. Abnahme mit dem hängenden Testserver aus RB-117 als `origin` eines Projekts im Test-Pool: „Stand holen“ über die Menüleiste bzw. ⌘R, Fensterbild zeigt „Hole Stand …“ mit dem Knopf; nach „Abbrechen“ (Handprobe, vom Eigentümer zu bestätigen – oder im Debug-Start per zusätzlichem Startwert auslösen) ist die Symbolleiste wieder frei.
- **Risiken / Abhängigkeiten:** Ein abgebrochenes `fetch` hinterlässt nichts Halbes (git schreibt Refs erst am Ende); ein abgebrochenes `push` kann den Stand schon übertragen haben – die Meldung sagt deshalb „abgebrochen“, nicht „nichts gesichert“. Archiv-Aktionen (`gh`) bekommen kein Abbrechen. Nach RB-117 (gleiche Stellen in `Shell.swift`/`GitSync.swift`) und RB-24.

---

## Stapel 5 – Doku & CI

Die Doku-Karten beschreiben den Stand **nach** den Stapeln 1–4. Wird eine dort genannte Karte nicht umgesetzt, den betreffenden Satz weglassen (jeweils vermerkt) – nichts dokumentieren, was es nicht gibt.

### RB-108 · CI baut das Linux-Binary so, wie das Installationsskript es ausliefert, und startet es
- **Priorität:** P2
- **Bereich:** CI
- **Problem:** Der Job `test-linux` führt nur `swift test` und `swift build -c release` aus (`.github/workflows/ci.yml:12-22`). Der Befehl des Installationsskripts (`--static-swift-stdlib`) wird nie gebaut, das Binary nie gestartet, fremde dynamische Abhängigkeiten nie geprüft – so blieb die libcurl-Abhängigkeit unbemerkt (RB-41). Geprüft wird nur Swift 6.0 (lokaler Lauf `swift:6.0-jammy`: 50 Tests grün, `$BELEGE/linux/test.log`).
- **Ziel:** `test-linux` läuft als Matrix über `swift:6.0-jammy` und eine aktuelle Toolchain (`swift:6.2-noble`, sofern der Tag existiert) und hat zwei zusätzliche Schritte: (a) „Install script builds a standalone rb“: `./scripts/install-linux.sh`, danach `"$HOME/.local/bin/rb" --version` und `"$HOME/.local/bin/rb" hilfe` (Exit 0); (b) „No unexpected shared libraries“: die Basisnamen aus `ldd "$HOME/.local/bin/rb"` dürfen nur mit `linux-vdso`, `libc.`, `libm.`, `libstdc++`, `libgcc_s`, `ld-linux` beginnen – sonst schlägt der Schritt fehl und gibt die Liste aus.
- **Umsetzung:**
  1. Vorab prüfen, dass der Tag existiert: `docker manifest inspect swift:6.2-noble` (sonst den neuesten vorhandenen `swift:6.x-noble`-Tag nehmen).
  2. `ci.yml`: `strategy: { fail-fast: false, matrix: { image: ["swift:6.0-jammy", "swift:6.2-noble"] } }`, `container: ${{ matrix.image }}`.
  3. Schritte (a) und (b) nach „Run Swift tests“ einfügen; `HOME` **nicht** umbiegen (in Actions-Containern ist `HOME=/github/home`; das Skript kopiert nach `$HOME/.local/bin`). Der bisherige Schritt `swift build -c release` entfällt im Linux-Job.
  4. Filter für (b): `ldd "$HOME/.local/bin/rb" | awk '{print $1}' | xargs -n1 basename | grep -Ev '^(linux-vdso|libc\.|libm\.|libstdc\+\+|libgcc_s|ld-linux)' && exit 1 || true` (Basisnamen, weil `ld-linux` als Pfad erscheint).
  5. Meldet die neuere Toolchain eine Warnung zu `Sources/RelayboxCore/Models.swift:277` (`init(cString:)` veraltet): auf `String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)` umstellen (gleiche Form wie `Sources/rb/RBMain.swift:333`).
- **Tests & Abnahme:** Lokal: `docker run --rm -v "$PWD":/src:ro swift:6.0-jammy bash -c 'cp -r /src /w && cd /w && rm -rf .build && ./scripts/install-linux.sh && ~/.local/bin/rb --version && ldd ~/.local/bin/rb'` – ohne `libcurl` in der Ausgabe. Beide Matrix-Läufe grün (nach einem vom Eigentümer freigegebenen Push).
- **Risiken / Abhängigkeiten:** Erst nach RB-41 – vorher schlägt Schritt (b) (zu Recht) fehl. Die Matrix verdoppelt die Linux-Laufzeit. Gleiche Datei wie RB-109.

### RB-109 · CI-Workflow mit ausdrücklich lesendem Token und fest gepinnter Checkout-Action
- **Priorität:** P3
- **Bereich:** CI
- **Problem:** `.github/workflows/ci.yml` hat keinen `permissions:`-Block; `actions/checkout@v5` (Z. 18 und 28) ist nach Tag statt nach Commit gepinnt. Der Workflow läuft für Pull Requests eines öffentlichen Repos und führt deren Code aus (`swift test`). Heute ist das Token laut Repo-Einstellung bereits nur lesend (`default_workflow_permissions: read`) – die Karte macht das ausdrücklich und unabhängig von der Einstellung.
- **Ziel:** Oben im Workflow `permissions:` mit `contents: read`. Beide Checkouts auf den Commit-SHA der verwendeten v5-Fassung gepinnt (Kommentar `# v5`), mit `persist-credentials: false`.
- **Umsetzung:**
  1. Nach dem `on:`-Block einfügen: `permissions:` / `  contents: read`.
  2. SHA ermitteln: `git ls-remote https://github.com/actions/checkout refs/tags/v5` (nur lesend); beide `uses:`-Zeilen durch `uses: actions/checkout@<SHA> # v5` ersetzen und `with:` / `  persist-credentials: false` ergänzen.
- **Tests & Abnahme:** YAML gültig (`python3 -c 'import yaml,sys; yaml.safe_load(open(".github/workflows/ci.yml"))'`). Nach einem freigegebenen Push zeigt der Lauf unter „Set up job“ → „GITHUB_TOKEN Permissions“ nur `Contents: read`; beide Jobs grün.
- **Risiken / Abhängigkeiten:** Künftige Release-/Artefakt-Jobs brauchen eigene, jobweise gesetzte Rechte. Gleiche Datei wie RB-108.

### RB-110 · `install-linux.sh` prüft Voraussetzungen und gibt den passenden Suchpfad-Tipp
- **Priorität:** P3
- **Bereich:** CLI
- **Problem:** Ohne Swift bricht das Skript mit der rohen Shell-Meldung „swift: command not found“ ab (`scripts/install-linux.sh:6-10`). Der PATH-Tipp schreibt immer nach `~/.profile` (:24-29): zsh und fish lesen die Datei nicht, bash nicht, wenn `~/.bash_profile` existiert. Ein Hinweis zum späteren Aktualisieren fehlt (unter Linux gibt es keinen Update-Hinweis in `rb`). Beleg: `$BELEGE/linux/exp1.log`.
- **Ziel:** Fehlt `swift`: „✗ Swift fehlt. Relaybox braucht die Swift-6-Toolchain: https://www.swift.org/install/linux/ – danach dieses Skript nochmal starten.“ (Exit 1). Fehlt `git`: Warnung am Ende „! git fehlt – rb braucht es zum Arbeiten. Bitte über die Paketverwaltung installieren.“ (kein Abbruch). Der PATH-Tipp nennt die Datei passend zur Login-Shell (`$SHELL`): zsh → `~/.zshrc`, fish → Zeile `fish_add_path ~/.local/bin`, bash → `~/.bashrc`, sonst `~/.profile`; dazu wie bisher die Zeile für das laufende Terminal. Letzte Zeile immer: „  Aktualisieren: im Klon `git pull` und dieses Skript erneut starten.“
- **Umsetzung:**
  1. Vor dem Build: `command -v swift >/dev/null 2>&1 || { echo "…"; exit 1; }`.
  2. `case "${SHELL##*/}" in zsh) RC="~/.zshrc";; bash) RC="~/.bashrc";; fish) RC="";; *) RC="~/.profile";; esac` und den Tipp damit zusammensetzen (fish: eigener Text).
  3. git-Warnung und Abschlusszeile in beiden Zweigen (PATH vorhanden / fehlt) ausgeben.
- **Tests & Abnahme:** `bash -n scripts/install-linux.sh` ohne Befund (`shellcheck`, wenn vorhanden). Docker: (a) `ubuntu:22.04` ohne Swift → deutscher Fehltext, Exit 1; (b) `swift:6.0-jammy` mit `SHELL=/usr/bin/zsh` → Tipp nennt `~/.zshrc`; mit `SHELL=/usr/bin/fish` → `fish_add_path`.
- **Risiken / Abhängigkeiten:** `~/.bashrc` wirkt in reinen Login-Shells nur, wenn `~/.profile`/`~/.bash_profile` sie einbindet (Standard bei Debian/Ubuntu). Gleiche Zeilen (19, 29) wie RB-61 – nacheinander.

### RB-111 · README-Schnellstart: Voraussetzungen, richtiger Knopfname, Suchpfad-Schritt, Linux vollständig
- **Priorität:** P2
- **Bereich:** Doku
- **Problem:** (1) Das README nennt den Knopf „**`rb` installieren**“ (`README.md:20-22`); in der App heißt er „`rb` in ~/.local/bin installieren“ im Abschnitt „Terminal-Befehl (`rb`)“ (`App/Mac/SettingsView.swift:13-19`). (2) Für macOS stehen keine Voraussetzungen (macOS 15 laut `App/project.yml:5`, git, eine KI-CLI, `~/.local/bin` im Suchpfad – die App legt nur den Link an). (3) Der Linux-Block (`README.md:24-32`) ruft direkt nach dem Skript `rb pool setzen …` auf – ohne `~/.local/bin` im PATH scheitert das mit „rb: command not found“ (Beleg `$BELEGE/linux/exp1.log`). Nicht erwähnt: `gh` für die Archiv-Befehle, `wl-clipboard`/`xclip` für Bilder im Cockpit, wo Projekte erwartet werden, wie man aktualisiert.
- **Ziel:**
  - macOS, neue Zeile vor Schritt 1: „Voraussetzung: macOS 15 oder neuer, `git` und mindestens eine KI-CLI (`claude`, `codex`, `agy` oder `copilot`). Für das Archivieren zusätzlich `gh` (GitHub CLI).“ Schritt 2 endet: „… und klicke unter **Einstellungen › KI & CLI (rb)** auf **`rb` in ~/.local/bin installieren**. Liegt `~/.local/bin` noch nicht in deinem `PATH`, ergänze in `~/.zshrc`: `export PATH="$HOME/.local/bin:$PATH"`.“
  - Linux-Abschnitt „### Linux (Terminal-Cockpit `rb`)“: „Voraussetzung: Swift-6-Toolchain (swift.org/install/linux), `git` und mindestens eine KI-CLI. Optional: `gh` (GitHub CLI) für `rb archivieren`/`rb archiv`, `wl-clipboard` (Wayland) oder `xclip` (X11) für Bilder aus der Zwischenablage.“ Codeblock: `git clone …` (Adresse unverändert), `cd relaybox`, `./scripts/install-linux.sh`, `rb pool                 # zeigt erkannte Sync-Ordner und den passenden Befehl`, `rb pool setzen <dein Sync-Ordner>/Relaybox-Pool`, `rb`. Darunter: „Meldet das Skript, dass `~/.local/bin` nicht im Suchpfad liegt, erst die beiden dort gezeigten Zeilen ausführen (dauerhaft und für dieses Terminal). Projekte erwartet `rb` unter `~/Developer` (dorthin klont `rb sync`); ändern mit `rb pool projekte <Ordner>`. **Aktualisieren:** im Klon `git pull`, dann `./scripts/install-linux.sh` erneut.“
  - Befehlsliste: die Ergänzungen aus RB-49 (`rb hilfe`, `rb --version`, `rb install`, `-p <Projekt>`); darunter ein Satz: „Außerhalb eines Projektordners wählt `-p <Projekt>` das Projekt, z. B. `rb -p wetterstation ideen`.“
- **Umsetzung:**
  1. `README.md:20-22` und `:24-32` nach Zieltext ändern.
  2. Sätze nur aufnehmen, wenn die Karte umgesetzt ist: „ändern mit `rb pool projekte <Ordner>`“ (RB-59); der Kommentar „… und den passenden Befehl“ (RB-61). Ist RB-41 **nicht** umgesetzt, bei den Linux-Voraussetzungen `libcurl4` als Laufzeit-Bibliothek nennen.
  3. Befehlsliste mit `rb hilfe` abgleichen (eine Quelle: RB-49).
- **Tests & Abnahme:** Jeder im README fett genannte App-Text existiert wörtlich (`grep -n 'in ~/.local/bin installieren' App/Mac/SettingsView.swift`). Linux-Schnellstart wörtlich in einem frischen `swift:6.0-jammy`-Container durchspielen (mit dem PATH-Schritt): `rb pool` und `rb` starten ohne Fehler. `rb -p <Projekt> ideen` läuft auf einem Test-Pool.
- **Risiken / Abhängigkeiten:** Zuletzt im Doku-Stapel umsetzen (hängt an RB-61, RB-59, RB-60, RB-41, RB-49). Beispielnamen bleiben erfunden – keine persönlichen Werte.

### RB-112 · README dokumentiert die Tasten im Cockpit
- **Priorität:** P2
- **Bereich:** Doku
- **Problem:** Das README beschreibt das Zwei-Spalten-Cockpit als Kernstück, nennt aber nur `Enter` und `R` beiläufig (`README.md:10, 14`). Die über 25 Tasten (`Sources/rb/TUI.swift:214-321`) stehen weder im README noch in `rb hilfe`; die Tastenleiste (141 Zeichen, :771) ist in üblichen Fenstern abgeschnitten, das `?`-Overlay unvollständig (:848-860).
- **Ziel:** Neuer README-Abschnitt „## Tasten im Cockpit“ nach „Wichtigste Befehle“ (Stand nach Stapel 1 und 3):
  ```text
  ↑/↓ oder j/k   Zeile wählen             Tab, ←/→     Spalte wechseln, Gruppe auf-/zuklappen
  Enter          KI starten (Auswahl)     o oder i     Details ansehen
  n              Neu (Idee/Bug/Feature)   Leertaste    Markieren bzw. auf-/zuklappen
  f              Als Fertig markieren     x            Löschen (fragt nach)
  v              Ideen vorschlagen        a            Ausarbeiten
  p              Prüfen (Zweit-KI)        d            Design / Bild
  s              Stand holen (sync)       u            Stand sichern (park)
  R              Neue Fassung             r            Anzeige neu laden
  /              Filtern                  :            rb-Befehl eingeben (z. B. :archiv)
  ?              Alle Tasten              q            Beenden
  Esc            Zurück: Filter leeren, Markierung aufheben, zur Projektspalte (beendet nie)
  In den Details: e Bearbeiten · c Kriterium · g Bild aus der Zwischenablage · f Fertig · x Löschen
  ```
  Darunter ein Satz: „KI-Sitzungen starten nur auf Tastendruck – Relaybox baut nie von selbst.“ In `rb hilfe` steht unter EINSTIEG der Hinweis auf `?` (bereits Teil von RB-49).
- **Umsetzung:**
  1. `README.md`: Abschnitt einfügen. Vorher mit dem tatsächlichen Stand abgleichen – maßgeblich ist der Hilfetext im Cockpit (`helpLines` aus RB-74): Ist RB-65 nicht umgesetzt, lautet die Esc-Zeile „Esc  Zurück: Filter leeren, Markierung aufheben, zur Projektspalte, zuletzt Beenden“; ist RB-15 nicht umgesetzt, „x oder ⌫“; mit RB-77 zusätzlich „Bild↑/Bild↓, g/G  Seitenweise, Anfang/Ende“; mit RB-72 in der Details-Zeile „Leertaste Abhaken · - Kriterium entfernen“.
- **Tests & Abnahme:** Im Pseudo-Terminal auf einem Test-Pool: jede im README genannte Taste löst die genannte Aktion aus (Stichprobe `?`, `/`, `o`, `e`, `n`, `Esc`); `rb hilfe | grep 'zeigt dort alle Tasten'` trifft.
- **Risiken / Abhängigkeiten:** Nach Stapel 3 umsetzen. Der Kommentar an `helpLines` (RB-74) verweist auf diesen Abschnitt.

### RB-113 · README erklärt, wo Einstellungen und Pool-Daten liegen
- **Priorität:** P2
- **Bereich:** Doku
- **Problem:** Nirgends steht, wo Relaybox seine Einstellungen ablegt und was im Pool liegt: `~/.config/relaybox/config` (POOL/PROJECTS/MACHINE; `Sources/RelayboxCore/Models.swift:285-319`), `~/.config/relaybox/tui-state.json` (`Sources/rb/TUI.swift:110-112`), die Vorrang-Variablen `RELAYBOX_POOL`/`RELAYBOX_PROJECTS`, der Standard-Projektordner `~/Developer`, der Pool-Aufbau (`Sources/RelayboxCore/TaskPool.swift:21-34`). Der Rechnername lässt sich weder in der App noch per `rb` einstellen (`App/Mac/SettingsView.swift:81-83`: nur Anzeige) – ohne Doku weiß niemand von der Zeile `MACHINE=`. Der bekannte iCloud-Punkt (noch nicht geladene Dateien lassen `rb status` auf einem frisch verbundenen Rechner minutenlang still warten) ist nicht erwähnt, obwohl das README iCloud Drive nennt. Aktualisieren und Entfernen fehlen.
- **Ziel:** Neuer README-Abschnitt „## Wo liegt was?“ vor „## Aus dem Quellcode bauen“:
  1. **Auf jedem Rechner:** `~/.config/relaybox/config` – „`POOL=` Sync-Ordner, `PROJECTS=` Ordner mit deinen Projekten (Standard `~/Developer`), `MACHINE=` Name dieses Rechners (Standard: Hostname; erlaubt sind Buchstaben, Ziffern, `-`, `_`, `.`). Zwei Rechner dürfen nicht denselben Namen tragen.“; `~/.config/relaybox/tui-state.json` – „zuletzt gewähltes Projekt, zugeklappte Kategorien“; `<Projekt>/.relaybox/backlog.md` – „Spiegel des Backlogs für die KI, wird nicht eingecheckt“.
  2. **Im Pool (für alle Rechner):** `projects.conf` (Projektliste), `organize.json` (Kategorien, KI-Rollen), `projects/<Name>/tasks|features|attachments`, `inbox/` (mit `inbox/attachments/`), `archive/`; Satz: „Diese Dateien schreibt nur Relaybox.“
  3. „Für Tests und Skripte gehen `RELAYBOX_POOL` und `RELAYBOX_PROJECTS` vor der Konfigurationsdatei; `RELAYBOX_CONFIG` legt die Konfigurationsdatei selbst an einen anderen Ort.“
  4. „iCloud Drive: Lass den Pool-Ordner im Finder dauerhaft auf den Mac laden. Sonst wartet `rb` auf einem frisch verbundenen Rechner beim ersten Lesen, bis iCloud alle Dateien geladen hat.“
  5. „Aktualisieren: macOS – neue ZIP von den Releases; Linux – `git pull && ./scripts/install-linux.sh`. Entfernen: App in den Papierkorb, `~/.local/bin/rb` und `~/.config/relaybox` löschen; der Pool-Ordner bleibt.“
  6. Nur mit den jeweiligen Karten: „Den Namen dieses Rechners ändert `rb rechner <Name>` oder die Mac-App unter Einstellungen › Pool & Rechner.“ (RB-122, RB-129); „Ob es eine neuere Fassung gibt, zeigt `rb update`.“ (RB-123); der Satz zur Update-Abfrage der App steht in RB-131; „Wartet `rb` länger als zwei Sekunden auf den Pool, sagt es das.“ (RB-121).
- **Umsetzung:**
  1. Abschnitt einfügen. Sätze nur aufnehmen, wenn umgesetzt: `RELAYBOX_CONFIG` (RB-29); die Zeichenregel für `MACHINE=` (RB-28); unter Linux zusätzlich „Ist `XDG_CONFIG_HOME` gesetzt, liegt die Konfiguration unter `$XDG_CONFIG_HOME/relaybox`.“ (RB-33); „Den Projekte-Ordner ändert `rb pool projekte <Ordner>`.“ (RB-59); „Nach einem Pool-Umzug liegt im alten Ordner `UMGEZOGEN.json`; die anderen Rechner bekommen dort einen Hinweis.“ (RB-31).
  2. Den genauen Finder-Wortlaut für iCloud nicht nennen (ungeprüft) – bei der neutralen Formulierung bleiben.
- **Tests & Abnahme:** Jede genannte Datei/Variable ist per grep im Code belegt (`RELAYBOX_POOL`, `tui-state.json`, `projects.conf`, `organize.json`, `archive`, `inbox`); `RELAYBOX_POOL=<Test-Pool> rb pool` zeigt den Test-Pool.
- **Risiken / Abhängigkeiten:** Keine persönlichen Pfade verwenden. Der Satz zu gleichnamigen Rechnern passt zu RB-10 (dort wird der Fall abgefangen, die Empfehlung bleibt richtig).

### RB-114 · `AGENTS.md` auf den Stand des Codes bringen
- **Priorität:** P3
- **Bereich:** Doku
- **Problem:** Die Kern-Modulliste im Abschnitt „Struktur“ nennt `Shell` und `TerminalKeys` nicht; die App-Zeile kennt nur „Menüleiste + 3 Spalten + Inspektor + 2 Einstellungs-Reiter“ (Eingang und Archiv fehlen); die Testzeile nennt „Antriebsregeln, Pool-CRUD, Prüf-Badges, Pool-Umzug und Update-Vergleich“ – tatsächlich gibt es fünf Testdateien inkl. Git-Sync, Legacy-Import, Archiv, Shell, Tasten. Dass die Versionsnummer an zwei Stellen steht (`Sources/rb/RBMain.swift:6`, `App/project.yml:48`) und wie man Oberflächen ohne echten Pool prüft, steht nirgends.
- **Ziel:** `AGENTS.md` › Struktur:
  - Kern: „…, `ProjectArchive` (+ `GitHubCLI`, `Trash`), `Shell` (einziger Prozess-Starter), `TerminalKeys` (Tasten-Decoder, `ScrollWindow`, `ShellWords`)“ – plus die in diesem Plan neu entstandenen Dateien (z. B. `Paths`, `CLIArguments`), soweit vorhanden.
  - App: „Menüleiste + Seitenleiste (Eingang, Projekte nach Kategorie, Archiv) + 3 Spalten `Ideen | Bauen | Fertig` oder Liste + Inspektor + 2 Einstellungs-Reiter“.
  - Tests: „Antriebsregeln, Pool-CRUD, Prüf-Badges, projects.conf/organize.json, Git-Sync (park/sync mit echtem git in Temp-Ordnern), Legacy-Import, Archiv (mit `FakeGitHub`), Shell, Tasten-Decoder, Update-Vergleich. `Sources/rb` und `App/Mac` haben keine Tests – testbare Logik gehört deshalb als reine Funktion in den Kern.“
  Neue Pflichtregeln: „**Version:** steht in `Sources/rb/RBMain.swift` (`version`) und `App/project.yml` (`MARKETING_VERSION`) – immer beide ändern.“ (nach RB-137: „… steht in `Sources/RelayboxCore/Version.swift` und `App/project.yml` – immer beide ändern; `swift test` vergleicht sie.“) und „**Oberfläche prüfen:** nie am echten Pool. `RELAYBOX_POOL` und `RELAYBOX_PROJECTS` auf Temp-Ordner mit erfundenen Projekten setzen (und `RELAYBOX_CONFIG` auf eine Temp-Datei); Cockpit im Pseudo-Terminal, Mac-App als Debug-Build mit denselben Variablen starten und nur ihr Fenster aufnehmen. In so einer Sitzung nie den Pool in den Einstellungen ändern, solange die Konfiguration nicht umgeleitet ist.“
- **Umsetzung:**
  1. Die drei Strukturzeilen am Text festmachen (nicht an Zeilennummern) und ersetzen; Modulliste gegen `ls Sources/RelayboxCore` abgleichen.
  2. Die zwei Punkte unter „Pflichtregeln für Änderungen“ anfügen (`RELAYBOX_CONFIG` nur nennen, wenn RB-29 umgesetzt ist).
- **Tests & Abnahme:** Jede in `AGENTS.md` genannte Datei/jedes Modul existiert (`ls Sources/RelayboxCore Sources/rb App/Mac Tests/RelayboxCoreTests`).
- **Risiken / Abhängigkeiten:** Zuletzt im Doku-Stapel. Andere Karten ergänzen einzelne Sätze in `AGENTS.md` (RB-41, RB-33, RB-19, RB-115, RB-124, RB-136, RB-137, RB-138) – nicht überschreiben. Neue Kern-Dateien der Lücken-Runde für die Modulliste: `TerminalLaunch` (RB-120), `SlowNotice` (RB-121), `Version` (RB-137).

### RB-115 · Regel: Commits im öffentlichen Repo nur mit der noreply-Adresse
- **Priorität:** P3
- **Bereich:** Doku
- **Problem:** Alle Commits des öffentlichen Repos tragen eine von zwei privaten Mail-Adressen des Autors (`git log --all --format='%ae' | sort | uniq -c` → zwei Adressen; hier bewusst nicht zitiert). Das widerspricht der Regel „öffentliches Repo: keine persönlichen Werte“. Sonst fand die Suche nichts Geheimes (keine Tokens, Schlüssel, Team-IDs, IPs, Hostnamen oder Nutzerpfade im Baum oder in der Historie).
- **Ziel:** `AGENTS.md` nennt die Regel. Neue Commits tragen – nach einem Handgriff des Eigentümers – die GitHub-noreply-Adresse des Kontos.
- **Umsetzung:**
  1. `AGENTS.md` › Pflichtregeln, beim Punkt zum öffentlichen Open-Source-Repo ergänzen: „Commits nur mit der GitHub-noreply-Adresse des Kontos (`git config user.email` im Klon setzen), nie mit einer privaten Adresse.“
  2. **Nicht Teil der Umsetzung, sondern Handgriff/Entscheidung des Eigentümers:** (a) in jedem Klon `git config user.email <noreply-Adresse>` setzen (Adresse steht auf github.com unter Settings › Emails); (b) entscheiden, ob die bestehende Historie so bleibt oder einmalig umgeschrieben wird (Force-Push, bricht fremde Klone und Tag-Signaturen). Die umsetzende KI ändert weder `git config` noch die Historie und zitiert die Adressen nirgends.
- **Tests & Abnahme:** Der Satz steht in `AGENTS.md`. Nach dem Handgriff des Eigentümers zeigt `git log -1 --format=%ae` des nächsten Commits die noreply-Adresse.
- **Risiken / Abhängigkeiten:** Braucht eine Entscheidung des Eigentümers. Gleiche Datei wie RB-114.

### RB-136 · CI baut die Mac-App
- **Priorität:** P2
- **Bereich:** CI
- **Problem:** `.github/workflows/ci.yml` führt in beiden Jobs nur `swift test` und `swift build -c release` aus (:19-22, :29-32). Die Mac-App (`App/Mac`, rund 2100 Zeilen, kein Test-Ziel) wird in der CI nie gebaut, obwohl `AGENTS.md` den Build als Pflichtprüfung nennt („Bei Änderungen an `App/Mac/`: … `xcodebuild … build` muss grün sein“). Ein Kern-Umbau, der die App bricht (viele Karten dieses Plans ändern Kern-Signaturen, z. B. RB-24), fällt erst lokal auf. Nachgeprüft: Der Build braucht keine Signatur – `xcodebuild -project Relaybox.xcodeproj -scheme Relaybox -configuration Debug -derivedDataPath <dd> CODE_SIGNING_ALLOWED=NO build` endet lokal mit „** BUILD SUCCEEDED **“, und `Relaybox.app/Contents/MacOS/rb` ist eingebettet.
- **Ziel:** Der Job `test-macos` baut nach den Swift-Tests die App und prüft, dass `rb` im Bundle liegt. Der Job läuft auf einem festen Runner-Abbild, das zu `App/project.yml` passt (macOS 15, Xcode 16).
- **Umsetzung:**
  1. `ci.yml`, Job `test-macos`: `runs-on: macos-15` (statt `macos-latest`).
  2. Nach „Build rb release binary“ neuer Schritt:
     ```yaml
     - name: Build Mac app
       run: |
         command -v xcodegen >/dev/null || brew install xcodegen
         cd App
         xcodegen generate
         xcodebuild -project Relaybox.xcodeproj -scheme Relaybox -configuration Debug \
           -derivedDataPath "$RUNNER_TEMP/dd" CODE_SIGNING_ALLOWED=NO build
         test -x "$RUNNER_TEMP/dd/Build/Products/Debug/Relaybox.app/Contents/MacOS/rb"
     ```
  3. `AGENTS.md` › Pflichtregeln: beim App-Build ergänzen „(läuft auch in der CI)“.
- **Tests & Abnahme:** Lokal denselben Befehl mit `CODE_SIGNING_ALLOWED=NO` ausführen → „BUILD SUCCEEDED“, `rb` im Bundle. Nach einem vom Eigentümer freigegebenen Push: Job `test-macos` grün, der Schritt „Build Mac app“ erscheint im Protokoll. Gegenprobe im Zweig: ein absichtlicher Tippfehler in `App/Mac/ContentView.swift` lässt den Schritt scheitern (nicht einchecken).
- **Risiken / Abhängigkeiten:** `brew install xcodegen` kostet nur dann Zeit, wenn das Abbild es nicht mitbringt. Der feste Runner muss beim Anheben des Mindestsystems mitgezogen werden. Gleiche Datei wie RB-108 und RB-109 (dort: Token-Rechte, gepinnte Action) – nacheinander umsetzen. UI-Tests sind bewusst nicht Teil dieser Karte (Zustände für Bilder: RB-124).

### RB-137 · Die Versionsnummer steht im Kern; ein Test vergleicht sie mit der App
- **Priorität:** P3
- **Bereich:** Tests
- **Problem:** Die Fassung steht an zwei Stellen von Hand: `Sources/rb/RBMain.swift:6` (`version = "1.0.0"`) und `App/project.yml:48` (`MARKETING_VERSION: "1.0.0"`), dazu als Rückfallwert in `App/Mac/RelayboxStore.swift:10` (`?? "1.0.0"`). Nichts prüft, dass sie übereinstimmen (bekannter Punkt); RB-114 hält es nur als Merksatz fest. Laufen sie auseinander, meldet `rb --version` eine andere Fassung als die App, und die Update-Abfrage der App vergleicht mit der falschen Zahl.
- **Ziel:** Die Fassung von `rb` kommt aus dem Kern (`RelayboxVersion.current`). Ein Test schlägt fehl, sobald `MARKETING_VERSION` in `App/project.yml` davon abweicht. `AGENTS.md` nennt die zwei Stellen.
- **Umsetzung:**
  1. Neue Datei `Sources/RelayboxCore/Version.swift`: `public enum RelayboxVersion { public static let current = "1.0.0" }`.
  2. `RBMain.swift:6`: `static let version = RelayboxVersion.current`. `RelayboxStore.appVersion`: Rückfallwert `RelayboxVersion.current`.
  3. Neuer Test in `Tests/RelayboxCoreTests/RelayboxCoreTests.swift`, `testAppVersionMatchesCore`: `App/project.yml` relativ zu `#filePath` lesen (`…/Tests/RelayboxCoreTests/X.swift` → drei Ebenen hoch → `App/project.yml`), die Zeile `MARKETING_VERSION: "<x>"` per regulärem Ausdruck holen, `XCTAssertEqual(x, RelayboxVersion.current)`; fehlt die Zeile, schlägt der Test fehl.
  4. `AGENTS.md` › Pflichtregeln (ersetzt den Satz aus RB-114): „**Version:** steht in `Sources/RelayboxCore/Version.swift` und `App/project.yml` (`MARKETING_VERSION`) – immer beide ändern; `swift test` vergleicht sie.“
- **Tests & Abnahme:** `swift test` grün (macOS und Linux-Lauf – die Datei liegt im Repo, der Test braucht kein Xcode). Gegenprobe: `MARKETING_VERSION` probeweise auf „9.9.9“ → der Test schlägt fehl (nicht einchecken). `rb --version` gibt weiter „relaybox 1.0.0“ aus.
- **Risiken / Abhängigkeiten:** `CURRENT_PROJECT_VERSION` (Build-Nummer) bleibt außen vor. RB-114 nennt `Sources/rb/RBMain.swift` als Ort – dort den Satz durch den aus Schritt 4 ersetzen. Grundlage für RB-138.

### RB-138 · Release-Ablauf der Mac-App: Anleitung und Skript ohne persönliche Werte
- **Priorität:** P2
- **Bereich:** Doku
- **Problem:** Die README verspricht „Lade die aktuelle `Relaybox-x.y.z.zip` von den GitHub Releases“ (`README.md:21`), und es gibt die Fassung `v1.0.0` mit dem Anhang `Relaybox-1.0.0.zip` (lesend geprüft: `https://api.github.com/repos/<Repo>/releases/latest` → `tag_name` „v1.0.0“, ein Anhang). Wie sie entsteht, steht nirgends im Repo: `scripts/` enthält nur `install-linux.sh`, `docs/` nur diesen Plan, `App/project.yml` keine Signatur-Einstellungen; die README nennt nur `xcodebuild … -configuration Release build` (:108). Die installierte 1.0.0 ist mit Developer ID signiert, App **und** eingebettetes `rb` tragen die Hardened Runtime (`codesign -dv`: `flags=0x10000(runtime)`), sie ist notarisiert und trägt das Ticket (`spctl -a -vv`: „accepted, source=Notarized Developer ID“; `stapler validate`: „worked“) – alles Handgriffe, die niemand nachlesen kann. `rb release` beauftragt die KI, „Release-Skripte, GitHub Releases …“ des Projekts zu prüfen (`Sources/rb/WorkflowCommands.swift:417-422`) – im eigenen Repo findet sie nichts. Die Update-Abfrage hängt zudem an einer stillen Abmachung: Tag `vX.Y.Z`, Anhang mit Endung `.zip` oder `.dmg`, kein „Pre-release“ (`Sources/RelayboxCore/GitHubUpdater.swift:31, 43, 49`).
- **Ziel:** `docs/release.md` beschreibt den Ablauf in Schritten; `scripts/release-mac.sh` baut, signiert, notarisiert und packt `build/Relaybox-<Fassung>.zip`. Persönliche Werte kommen nur aus der Umgebung: `RELAYBOX_SIGN_IDENTITY` (Name der Signatur-Identität im Schlüsselbund) und `RELAYBOX_NOTARY_PROFILE` (Name eines mit `xcrun notarytool store-credentials` angelegten Profils). Das Skript veröffentlicht nichts: Es endet mit den zwei Befehlen für Tag und Release, die der Eigentümer selbst ausführt.
- **Umsetzung:**
  1. `scripts/release-mac.sh` (bash, `set -euo pipefail`), Schritte mit je einer Zeile Ausgabe:
     1. Fassung lesen (`MARKETING_VERSION` aus `App/project.yml`), mit `RelayboxVersion.current` vergleichen (`grep` in `Sources/RelayboxCore/Version.swift`, RB-137) – ungleich → Abbruch „Versionsnummern stimmen nicht überein“.
     2. Abbruch, wenn die Arbeitskopie nicht sauber ist, der Tag `v<Fassung>` schon existiert oder `RELAYBOX_SIGN_IDENTITY` fehlt („RELAYBOX_SIGN_IDENTITY fehlt – Name der Developer-ID-Identität aus dem Schlüsselbund“).
     3. `swift test`.
     4. `cd App && xcodegen generate && xcodebuild -project Relaybox.xcodeproj -scheme Relaybox -configuration Release -derivedDataPath ../build/release CODE_SIGNING_ALLOWED=NO build`.
     5. Signieren von innen nach außen: `codesign --force --options runtime --timestamp --sign "$RELAYBOX_SIGN_IDENTITY" Relaybox.app/Contents/MacOS/rb`, dann die App mit `--entitlements App/Mac/Relaybox.entitlements`; `codesign --verify --deep --strict Relaybox.app`. (Bei der Identität `-` – nur zum Probieren – ohne `--timestamp`.)
     6. `ditto -c -k --keepParent Relaybox.app build/Relaybox-<Fassung>.zip`.
     7. Ohne `--ohne-notar`: `xcrun notarytool submit build/Relaybox-<Fassung>.zip --keychain-profile "$RELAYBOX_NOTARY_PROFILE" --wait`, `xcrun stapler staple Relaybox.app`, ZIP neu packen, `spctl -a -vv Relaybox.app`.
     8. Abschluss: Pfad der ZIP und die Zeilen „Jetzt selbst ausführen: git tag v<Fassung> && git push origin v<Fassung>“ und „gh release create v<Fassung> build/Relaybox-<Fassung>.zip --title "Relaybox <Fassung>" --notes-file <Änderungen>“.
  2. `docs/release.md`: Voraussetzungen (Xcode, XcodeGen, eine Developer-ID-Identität im Schlüsselbund, einmalig `xcrun notarytool store-credentials <Profilname>`); Ablauf (Fassung an beiden Stellen anheben → `scripts/release-mac.sh` → Tag und Release von Hand); die Abmachung für die Update-Abfrage (Tag `vX.Y.Z`, Anhang `Relaybox-X.Y.Z.zip`, nicht als „Pre-release“ markieren); Hinweis „Signieren und Notarisieren nur, wenn jemand am Mac sitzt – der Schlüsselbund fragt nach“; Linux: kein Binär-Download, `git pull && ./scripts/install-linux.sh`. Keine Namen, Team-IDs oder Profilnamen im Text.
  3. `README.md` › „Aus dem Quellcode bauen“: Verweis „Eine Fassung veröffentlichen: `docs/release.md`.“ `AGENTS.md`: derselbe Verweis bei „Updates“.
- **Tests & Abnahme:** `bash -n scripts/release-mac.sh` und – falls vorhanden – `shellcheck`. Probelauf ohne persönliche Werte: `RELAYBOX_SIGN_IDENTITY=- scripts/release-mac.sh --ohne-notar` in einer sauberen Arbeitskopie → `build/Relaybox-<Fassung>.zip` entsteht; nach dem Entpacken zeigt `codesign -dv Relaybox.app` und `codesign -dv Relaybox.app/Contents/MacOS/rb` jeweils die Laufzeit-Kennung (`runtime`) und „adhoc“. Fehlerfälle: ohne Variable → klare Meldung, Exit ≠ 0; mit geänderter `MARKETING_VERSION` → „Versionsnummern stimmen nicht überein“. Den echten Lauf (Developer ID, Notarisierung, Tag, Release) macht der Eigentümer; `grep -rn 'Developer ID Application:' scripts docs` findet keine Identität.
- **Risiken / Abhängigkeiten:** Der Ablauf ist aus dem Ergebnis der Fassung 1.0.0 abgeleitet (Signatur-Merkmale wie oben), nicht aus einem vorhandenen Skript – der erste echte Lauf des Eigentümers ist die eigentliche Abnahme. Kein Schritt pusht oder veröffentlicht (Regel: nur mit Freigabe). Nach RB-137. RB-114 (`AGENTS.md`) und RB-113 (README „Aktualisieren“) verweisen auf dieselben Stellen.

---

## Verworfen

- `sicherheit-altformat-befehl-quoting` – überholt: Der Knopf „Befehl kopieren“ entfällt mit RB-91 ganz (die App übernimmt den älteren Pool selbst); der Befund war zudem nur Robustheit (der Pfad stammt aus der eigenen Konfiguration, der Platzhalter führt in der Shell zu einem Syntaxfehler, nicht zu einer Aktion).

Kein weiterer bestätigter Befund wurde verworfen. Doppelte Befunde aus verschiedenen Blickwinkeln sind zusammengeführt; welche Karte welche Befunde trägt, zeigt der Anhang.

---

## Anhang: Herkunft der Karten

Kennungen der Befunde aus der Prüfung (je Blickwinkel), aus denen die Karte entstanden ist.

| Karte | Titel | Befunde |
|---|---|---|
| RB-1 | Abgestürzte oder fehlende Prüf-KI darf nicht als „Zurückgegeben“ gelten | `korrektheit-pruefer-absturz-ist-keine-rueckgabe` |
| RB-2 | Gescheiterter KI-Start darf das Vorhaben nicht nach „Bauen“ schieben und als „fertig (ungeprüft)“ markieren | `korrektheit-ki-start-fehlgeschlagen-wird-als-gebaut-notiert` |
| RB-3 | Abzeichen „geprüft ✓“ erlischt, sobald danach weitergebaut wird | `korrektheit-bestanden-abzeichen-bleibt-nach-neuer-sitzung` |
| RB-4 | `rb pruefen` schließt ohne Antwortmöglichkeit nicht mehr automatisch ab | `korrektheit-pruefen-schliesst-ohne-terminal-automatisch-ab` |
| RB-5 | `.relaybox/backlog.md` zählt nie als Änderung – auch in Worktrees und Submodulen | `korrektheit-backlog-spiegel-im-worktree`, `daten-sync-backlog-spiegel-worktree` |
| RB-6 | Nicht lesbare `projects.conf` wird nicht mehr als leere Liste überschrieben | `daten-sync-projektliste-unlesbar` |
| RB-7 | `organize.json`: unlesbare Datei oder unbekannter Wert setzt Kategorien und KI-Rollen nicht mehr zurück | `daten-sync-organize-unlesbar` |
| RB-8 | Nicht lesbare Vorhaben-Dateien verschwinden nicht mehr still | `daten-sync-vorhaben-unlesbar` |
| RB-9 | Zusammenführen von Konfliktkopien verliert weder Beschreibung noch Kriterien | `daten-sync-konflikt-merge-verliert-inhalt` |
| RB-10 | Zwei Rechner mit gleichem Namen überschreiben sich beim „Stand sichern“ nicht mehr | `daten-sync-park-gleicher-rechnername` |
| RB-11 | „Stand sichern“ committet kein ungelöstes Zusammenführen | `daten-sync-park-im-merge` |
| RB-12 | Projektname, IDs und Anhang-Namen aus dem Pool als Pfadteile prüfen | `sicherheit-namen-als-pfadteile` |
| RB-13 | Fehlender Pool-Ordner wird nicht mehr als leerer Pool behandelt und still angelegt | `cli-ux-pool-ordner-fehlt` |
| RB-14 | Cockpit: Eingefügter Text wird nie als Tastenbefehle ausgeführt | `tui-ux-paste-runs-commands` |
| RB-15 | Cockpit: Löschen nur mit `x`, Bestätigen nur mit `j`/`y` | `tui-ux-delete-confirm` |
| RB-16 | Cockpit: Vorhaben-Tasten wirken nur bei aktiver Vorhaben-Spalte | `korrektheit-cockpit-f-wirkt-auf-unsichtbare-auswahl`, `tui-ux-item-keys-need-item-pane` |
| RB-17 | Mac-App: Offener Inspektor sprengt das Fenster-Layout nicht mehr | `gui-ux-inspektor-sprengt-fenster` |
| RB-18 | Kreuz-Prüfung berücksichtigt alle Bau-KIs seit der letzten bestandenen Prüfung | `korrektheit-kreuzpruefung-nur-letzte-bau-ki` |
| RB-19 | Copilot prüft nie; für mit Copilot Gebautes muss der Hersteller genannt werden | `a11y-doku-copilot-gemini-aussage` |
| RB-20 | Prüf-Urteil: „OKAY …“ gilt nicht mehr als bestanden | `korrektheit-pruefurteil-wortgrenze` |
| RB-21 | Bau-KI ändern stellt einen unzulässig gewordenen Prüfer sichtbar um | `korrektheit-antriebe-bauen-aendert-pruefer-still` |
| RB-22 | Mac-App schreibt `organize.json` nicht mehr aus dem zwischengespeicherten Stand | `daten-sync-app-organize-cache` |
| RB-23 | Konfliktkopien von `projects.conf` werden zusammengeführt | `daten-sync-projektliste-konfliktkopien` |
| RB-24 | `GitSync.sync`/`park` liefern ein strukturiertes Ergebnis (Grund + Fachhinweis) | `gui-ux-sync-meldung-ohne-cli-befehl`, `daten-sync-sync-hinweis-abweichender-stand` |
| RB-25 | `rb sync` weist auf gesicherte Arbeit anderer Rechner auf einem anderen Branch hin | `korrektheit-sync-verschweigt-gesicherte-arbeit-anderer-branches` |
| RB-26 | Hinweis „Stand von <Rechner> weicht ab“ sagt, was zu tun ist | `daten-sync-sync-hinweis-abweichender-stand` |
| RB-27 | „Stand gesichert“ nur, wenn wirklich gesichert wurde | `daten-sync-park-meldet-falschen-erfolg` |
| RB-28 | `MACHINE=` aus der Konfiguration wird bereinigt, bevor es zum Ref-Namen wird | `korrektheit-rechnername-aus-konfiguration-bereinigen`, `daten-sync-rechnername-in-ref` |
| RB-29 | Konfigurationsdatei für Tests umleitbar (`RELAYBOX_CONFIG`) | `daten-sync-pool-umzug-pruefung`, `linux-projekte-ordner-einstellbar`, `daten-sync-setpool-schreibt-env-fest` |
| RB-30 | Pool-Umzug prüft jede Datei und hinterlässt keine halben Kopien | `daten-sync-pool-umzug-pruefung` |
| RB-31 | Nach „Pool umziehen“ erfahren die anderen Rechner davon | `daten-sync-pool-umzug-andere-rechner` |
| RB-32 | „Pool setzen/umziehen“ schreibt keine Umgebungswerte in die Konfiguration | `daten-sync-setpool-schreibt-env-fest` |
| RB-33 | Home und Konfigurationsordner folgen `$HOME` (und unter Linux `$XDG_CONFIG_HOME`) | `linux-home-und-xdg` |
| RB-34 | Ordner eines anderswo archivierten Projekts wird gemeldet | `daten-sync-archiv-ordner-anderer-rechner` |
| RB-35 | Relaybox klont nur innerhalb des Projekte-Ordners; `..`-Pfade aus dem Pool sind ungültig | `sicherheit-projektpfad-begrenzen` |
| RB-36 | `git clone` trennt Optionen von der Adresse aus dem Pool | `sicherheit-clone-argument-trennen` |
| RB-37 | Wieder-Aktivieren klont nur vom geprüften GitHub-Repo | `sicherheit-reaktivieren-remote-abgleich` |
| RB-38 | Steuerzeichen aus Pool-Texten erreichen das Terminal nicht | `sicherheit-terminal-steuerzeichen` |
| RB-39 | Freier Auftrag mit führendem „-“ wird nicht als Option der KI-CLI gelesen | `sicherheit-auftrag-mit-bindestrich` |
| RB-40 | Mac-App: „Öffnen“ bei Anhängen startet nur Bilder und PDFs | `sicherheit-anhang-oeffnen-nur-bilder` |
| RB-41 | Linux-Binary hängt nicht mehr an libcurl | `linux-static-binary-braucht-libcurl` |
| RB-42 | Archivieren unter Linux: Papierkorb auch auf anderen Laufwerken | `linux-papierkorb-anderes-laufwerk` |
| RB-43 | Optionen mit fehlendem oder unbekanntem Wert werden gemeldet statt ignoriert | `cli-ux-flag-werte` |
| RB-44 | `rb projekt`: unbekannte Unterbefehle und nicht vorhandene Projekte werden gemeldet | `korrektheit-projekt-remove-unbekannt-meldet-erfolg`, `cli-ux-projekt-unterbefehle` |
| RB-45 | `rb antriebe setzen`: unvollständige oder falsche Eingaben werden abgelehnt | `korrektheit-antriebe-auto-merge-wert-pruefen`, `cli-ux-antriebe-eingaben` |
| RB-46 | `rb start`/`rb release`: Enter wählt die als „(Standard)“ markierte KI | `korrektheit-start-auswahl-standard-ist-nicht-die-standard-ki` |
| RB-47 | `rb park` meldet Projekte, die nicht auf diesem Rechner liegen | `cli-ux-park-nicht-lokal`, `tui-ux-park-confirm` |
| RB-48 | `rb <Befehl> --help` zeigt die Nutzung; unbekannte Optionen werden abgelehnt | `cli-ux-befehl-hilfe` |
| RB-49 | `rb hilfe` nennt alle Befehle und Optionen in Alltagssprache | `cli-ux-hilfetext`, `a11y-doku-hilfe-optionen-fehlen`, `a11y-doku-hilfe-wortlaut` |
| RB-50 | `rb sync --alle` / `rb park --alle` wirken unabhängig vom aktuellen Ordner | `cli-ux-sync-alle` |
| RB-51 | `rb status` mit Spaltenköpfen, eindeutigen Zellen und „voraus/zurück“ | `cli-ux-status-zeile` |
| RB-52 | Park-Meldung bildet den Singular („1 Datei“) | `cli-ux-park-einzahl` |
| RB-53 | `rb antriebe`: Übersicht mit Rollenwörtern; nach dem Setzen wird sie gezeigt | `cli-ux-antriebe-rueckmeldung` |
| RB-54 | `rb pruefen` sagt, dass geprüft wird, und nennt ohne V-Nr ein Ergebnis | `cli-ux-pruefen-wartehinweis` |
| RB-55 | Mehrdeutige V-Nr: je Treffer der Zusatz, der sie eindeutig macht | `cli-ux-mehrdeutig-hinweis` |
| RB-56 | `rb ideen` über alle Projekte: „in Arbeit“ kennzeichnen, Leerzustand, Eingang zuletzt | `cli-ux-ideen-alle-projekte` |
| RB-57 | Farbe je Ausgabestrom; `TERM=dumb` und `NO_COLOR` nach Konvention | `cli-ux-farbe-streams` |
| RB-58 | `rb <Projekt> <Befehl>` nennt den richtigen Aufruf | `cli-ux-projekt-vor-befehl` |
| RB-59 | Projekte-Ordner per `rb` einstellbar und sichtbar | `linux-projekte-ordner-einstellbar` |
| RB-60 | `rb install` kopiert unter Linux und prüft den Suchpfad | `linux-rb-install-kopiert` |
| RB-61 | Einrichtungshinweise nennen den erkannten Sync-Ordner und unter Linux keine Mac-App | `linux-einrichtungshinweise` |
| RB-62 | Cockpit `g` unter Linux: fehlendes Zwischenablage-Werkzeug wird benannt | `linux-zwischenablage-werkzeug-fehlt` |
| RB-63 | Cockpit: Statusmeldung gilt bis zum nächsten Tastendruck und zeigt ihre Art | `tui-ux-status-message-clears` |
| RB-64 | Cockpit: Tastenleiste passt sich Breite und Spalte an; Hilfe und Ende immer sichtbar | `tui-ux-keybar-fits-width` |
| RB-65 | Cockpit: Esc beendet nie; längere Wartezeit für Escape-Folgen | `tui-ux-esc-never-quits` |
| RB-66 | Cockpit: aktiver Filter bleibt sichtbar; Esc im Filterfeld bricht ab; „Keine Treffer“ | `tui-ux-filter-visible` |
| RB-67 | Cockpit beachtet `NO_COLOR` und kommt ohne 24-Bit-Farbe aus; Auswahl trägt ein Zeichen | `tui-ux-color-modes` |
| RB-68 | Cockpit: Mindestgröße 60 × 12 mit klarer Meldung | `tui-ux-small-terminal` |
| RB-69 | Cockpit rechnet in Bildschirmspalten; Emoji bleiben in Titeln erhalten | `tui-ux-display-width` |
| RB-70 | Cockpit: Eingabefelder zeigen immer die Schreibstelle; Strg-U leert das Feld | `tui-ux-form-editing` |
| RB-71 | Cockpit: Detailansicht zeigt alles und lässt sich blättern | `tui-ux-detail-view` |
| RB-72 | Cockpit: Abnahmekriterien abhaken und entfernen | `tui-ux-criteria-toggle` |
| RB-73 | `rb kriterium`: Abnahmekriterien auch per Befehl pflegen | `tui-ux-criteria-toggle` |
| RB-74 | Cockpit: vollständige, blätterbare Hilfe in Alltagssprache | `tui-ux-help-complete` |
| RB-75 | Cockpit: Leerzustände erklären den nächsten Schritt | `tui-ux-empty-states` |
| RB-76 | Cockpit: `u` fragt vor dem Sichern nach, wenn Dateien geändert sind | `tui-ux-park-confirm` |
| RB-77 | Cockpit: Bild auf/ab, Pos1/Ende und g/G in Listen | `tui-ux-paging-keys` |
| RB-78 | Cockpit: kleine Aktionen laden nicht mehr alle Projekte samt git neu | `tui-ux-reload-scope` |
| RB-79 | Cockpit: KI-Auswahl nennt das Ziel und die passende Anzahl | `tui-ux-picker-shows-target` |
| RB-80 | Cockpit: Tippfehler in der Befehlszeile `:` bleiben im Cockpit | `tui-ux-command-line-inline-errors` |
| RB-81 | Cockpit: gewähltes Projekt bleibt in der Projektliste erkennbar | `tui-ux-project-selection-marker` |
| RB-82 | Cockpit-Kopfzeile: „geändert“ statt „offen“, Zahl in der Projektliste erklärt | `tui-ux-open-count-wording` |
| RB-83 | Projektzustand in der Seitenleiste: Symbol mit Form, Tooltip und VoiceOver-Text statt Farbpunkt | `a11y-doku-projektpunkt-nur-farbe` |
| RB-84 | Projekt, das auf diesem Mac nicht vorliegt, wird klar gezeigt und bietet „Jetzt holen“ | `gui-ux-nicht-lokal-anzeigen` |
| RB-85 | Hinweis nach „Stand holen“ spricht App-Sprache und bietet „Stand sichern“ an | `gui-ux-sync-meldung-ohne-cli-befehl` |
| RB-86 | Einstellungen zeigen das Ergebnis ihrer Aktionen an Ort und Stelle | `gui-ux-einstellungen-rueckmeldung`, `a11y-doku-app-backticks-woertlich` |
| RB-87 | Markierung, Filter und „Nur Bugs“ gelten je Projekt; „n markiert“ zählt richtig | `gui-ux-markierung-je-projekt` |
| RB-88 | Vorhaben löschen lässt sich widerrufen | `gui-ux-loeschen-widerrufen` |
| RB-89 | „Aus Relaybox entfernen“ fragt nach und sagt, was bleibt | `gui-ux-projekt-entfernen-rueckfrage` |
| RB-90 | Eingang ist immer sichtbar und nimmt neue Ideen direkt in der App auf | `gui-ux-eingang-immer-und-neu`, `a11y-doku-app-backticks-woertlich` |
| RB-91 | Älteren Pool direkt in der App übernehmen | `gui-ux-altformat-in-der-app-uebernehmen` |
| RB-92 | Blätter „Neue Idee/Bug/Feature“ und „Neue Kategorie“: Return legt an, Esc bricht ab | `gui-ux-blaetter-return-esc`, `a11y-doku-sheets-return-esc` |
| RB-93 | Menüpunkte und Tastenkürzel für Neu, Filtern, Neu einlesen, Ansicht, Details schließen | `gui-ux-menue-und-kuerzel`, `a11y-doku-kurzbefehle-neu-filtern` |
| RB-94 | Inspektor: Verlauf lesbar – übersetzte Marken, Datum und Rechner | `gui-ux-notizen-lesbar` |
| RB-95 | „Wieder aktivieren“ im Archiv fragt nach | `gui-ux-reaktivieren-bestaetigen` |
| RB-96 | Karten im Brett sind per Tastatur und VoiceOver zu öffnen | `a11y-doku-karten-tastatur-voiceover` |
| RB-97 | Listenansicht und Eingang: Auswahl mit Pfeiltasten, gewählte Zeile hervorgehoben | `a11y-doku-listen-auswahl` |
| RB-98 | Listenansicht nach Stufe gegliedert, Titel bündig, mit KI-Knöpfen | `gui-ux-liste-nach-stufe` |
| RB-99 | Symbol-Knöpfe bekommen Namen und Tooltip | `a11y-doku-symbolknoepfe-beschriften` |
| RB-100 | Meldungen werden von VoiceOver angesagt und bleiben lange genug stehen | `a11y-doku-toast-voiceover` |
| RB-101 | Farbige Kapseln: Text in Schwarz/Weiß, Farbe im Hintergrund – Kontrast ≥ 4,5:1 | `a11y-doku-kontrast-farbkapseln` |
| RB-102 | Markier-Kästchen und Karten-Knöpfe erreichen 3:1 Kontrast | `a11y-doku-kontrast-bedienelemente` |
| RB-103 | App-Texte ohne Git- und Entwicklerjargon; „geändert“ statt „offen“ für Dateien | `gui-ux-alltagssprache-stand`, `a11y-doku-app-fachbegriffe` |
| RB-104 | Erkannte Sync-Ordner als anklickbare Vorschläge – auch bei der Ersteinrichtung | `gui-ux-sync-ordner-vorschlaege` |
| RB-105 | Leeres Brett und Filter ohne Treffer erklären sich | `gui-ux-leere-spalten-und-kein-treffer` |
| RB-106 | Alle „Mit KI bearbeiten“-Knöpfe wählen die KI nach derselben Regel | `gui-ux-standard-ki-einheitlich` |
| RB-107 | „Bild erzeugen …“ im Menü „Aktionen“ der App | `gui-ux-bild-erzeugen-in-der-app` |
| RB-108 | CI baut das Linux-Binary so, wie das Installationsskript es ausliefert, und startet es | `linux-ci-static-smoke` |
| RB-109 | CI-Workflow mit ausdrücklich lesendem Token und fest gepinnter Checkout-Action | `sicherheit-ci-token-rechte` |
| RB-110 | `install-linux.sh` prüft Voraussetzungen und gibt den passenden Suchpfad-Tipp | `linux-install-skript-voraussetzungen` |
| RB-111 | README-Schnellstart: Voraussetzungen, richtiger Knopfname, Suchpfad-Schritt, Linux vollständig | `linux-readme-abschnitt`, `a11y-doku-readme-schnellstart` |
| RB-112 | README dokumentiert die Tasten im Cockpit | `a11y-doku-readme-cockpit-tasten` |
| RB-113 | README erklärt, wo Einstellungen und Pool-Daten liegen | `a11y-doku-readme-konfiguration` |
| RB-114 | `AGENTS.md` auf den Stand des Codes bringen | `a11y-doku-agents-md-veraltet` |
| RB-115 | Regel: Commits im öffentlichen Repo nur mit der noreply-Adresse | `sicherheit-commit-adressen` |
| RB-116 | `rb pruefen` erkennt, wenn die Prüf-KI in einem anderen Ordner gearbeitet hat | `luecke-pruef-ki-rechte` (beim Probelauf gefunden) |
| RB-117 | Git-Aufrufe ins Netz: Projekt wird zuerst genannt, Anmelde-Fehler auf Deutsch, Zeitgrenze bei stehender Verbindung | `luecke-git-rueckfragen-zeitgrenze` |
| RB-118 | Prüf-KI: festlegen, ob sie beim nicht-interaktiven Lauf Befehle ausführen darf – je KI-CLI belegt | `luecke-pruef-ki-rechte` |
| RB-119 | Update-Vergleich ordnet Vorabfassungen richtig ein | `luecke-update-funktion` |
| RB-120 | Der Terminal-Aufruf für `rb` aus der Mac-App wird im Kern gebildet und getestet | `luecke-terminal-start-aus-der-app` |
| RB-121 | `rb` sagt nach zwei Sekunden, dass es den Pool liest | `luecke-icloud-pool-laden` |
| RB-122 | `rb rechner`: Namen dieses Rechners anzeigen und ändern | `luecke-rechnername-projekte-ordner` |
| RB-123 | `rb update`: auf Wunsch nach einer neueren Fassung sehen | `luecke-update-funktion` |
| RB-124 | Mac-App: Zustände ohne Klick erreichbar (nur im Debug-Build) und ein Fensterbild-Skript im Repo | `luecke-app-abnahme-ohne-klick` |
| RB-125 | Mac-App liest den Pool im Hintergrund und zeigt „Lade Pool …“ | `luecke-icloud-pool-laden` |
| RB-126 | Archiv: Zeilen bleiben bei schmalem Fenster lesbar | `luecke-archiv-bildschirme` |
| RB-127 | Archiv: GitHub-Hinweis untereinander, in App-Worten und mit „Im Terminal anmelden“ | `luecke-archiv-bildschirme` |
| RB-128 | Archiv: Datum in deutscher Schreibweise | `luecke-archiv-bildschirme` |
| RB-129 | Einstellungen › „Dieser Rechner“: Name und Projekte-Ordner in der App ändern | `luecke-rechnername-projekte-ordner` |
| RB-130 | Einstellungen: Beschriftungen in Alltagssprache und mit denselben Rollenwörtern wie `rb antriebe` | `luecke-einstellungen-texte` |
| RB-131 | Update-Suche: Ergebnis sichtbar, Abfrage beim Start abschaltbar und nie im Testlauf | `luecke-update-funktion` |
| RB-132 | Menüleiste: „Relaybox-Fenster zeigen“ holt das Fenster immer nach vorn | `luecke-archiv-bildschirme` (Menüleiste) |
| RB-133 | Ohne Pool sind „Projekt“, „Kategorie“ und „Neu einlesen“ gesperrt | `luecke-archiv-bildschirme` (Willkommensbildschirm) |
| RB-134 | KI-Sitzungen öffnen im gewählten Terminal-Programm | `luecke-terminal-start-aus-der-app` |
| RB-135 | „Stand holen“ und „Stand sichern“ lassen sich in der App abbrechen | `luecke-git-rueckfragen-zeitgrenze` |
| RB-136 | CI baut die Mac-App | `luecke-app-abnahme-ohne-klick` |
| RB-137 | Die Versionsnummer steht im Kern; ein Test vergleicht sie mit der App | `luecke-release-ablauf` |
| RB-138 | Release-Ablauf der Mac-App: Anleitung und Skript ohne persönliche Werte | `luecke-release-ablauf` |
