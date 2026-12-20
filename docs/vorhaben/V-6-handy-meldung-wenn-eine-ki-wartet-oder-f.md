<!-- relaybox-doku: vorhaben=797CBAA2-8532-4DF5-9FFD-45A8A89F286D stand=2026-12-20T19:44:03Z pruefsumme=849494cbf20919a1 -->
# V-6 · Handy-Meldung, wenn eine KI wartet oder fertig ist

- **Feature:** –
- **Stand:** 20.12.2026 · Fertig · nicht geprüft
- **Dokumentiert mit:** Claude Code

## Ziel
Wenn eine KI-Sitzung im Terminal länger gearbeitet hat und dann wartet, soll eine Meldung aufs Handy kommen. Das gilt, wenn die KI fertig ist und auf die nächste Eingabe wartet, und wenn sie eine Freigabe braucht. So muss niemand am Rechner sitzen bleiben, bis die KI etwas braucht. Die Idee stammt aus T3 Code.

Die Beschreibung des Vorhabens nennt eine iOS-App und eine Meldung über den Pool. Gebaut wurde es anders: Nichts geht über den Pool und es gibt keine eigene App. Relaybox schickt einen kurzen Text per HTTP POST an eine Adresse, die nur auf diesem Rechner eingetragen ist, zum Beispiel ein ntfy-Thema.

## Fachliche Beschreibung
- **Einschalten:** `rb meldungen an <Adresse>` speichert die Adresse in der Konfiguration dieses Rechners, nie im Pool. Die Adresse muss mit `https://` oder `http://` beginnen. Sie darf höchstens 500 Zeichen haben und weder Leerzeichen noch Anführungszeichen enthalten. Die Hilfe schlägt ein ntfy-Thema mit schwer zu erratendem Namen vor, zum Beispiel `https://ntfy.sh/<geheimes-thema>`. Die Meldungen gelten ab dem nächsten KI-Start.
- **Zeigen, prüfen, ausschalten:**
  - `rb meldungen` zeigt, ob Meldungen an sind. Von der Adresse erscheinen nur Schema und Host, etwa `https://ntfy.sh/…`, denn der Rest ist oft das geheime Thema.
  - `rb meldungen test` schickt eine Probe-Meldung.
  - `rb meldungen aus` löscht die Adresse.
  - Der Befehl heißt auch `rb notices`.
  - `rb meldungen` ohne Wort und mit `test` gilt als reiner Lesebefehl. Kein Aufruf von `rb meldungen` überträgt danach gemeinsame Backlogs.
- **Wann eine Meldung kommt:** Gemeldet wird nur, wenn ein Schritt der KI mindestens eine Minute gedauert hat. Eine schnelle Antwort, während man ohnehin am Rechner sitzt, löst keine Meldung aus. Es gibt zwei Texte, beide mit dem Titel „Relaybox“:
  - „<KI> ist fertig und wartet auf dich – <Projekt> · <V-Nr> <Titel>“
  - „<KI> braucht eine Freigabe – <Projekt> · <V-Nr> <Titel>“

  Die Meldung nennt nur KI, Projekt und Vorhaben, nichts aus der Sitzung selbst.
- **Welche KIs:** Meldungen gibt es nur mit Claude Code und Codex. Mit Antigravity (`agy`) und Copilot sagt `rb` beim Start: „Meldungen aufs Handy gibt es mit <KI> hier nicht.“ Unter Windows gibt es noch keine Meldungen.
- **Beim Start:** Wenn Meldungen an sind, zeigt `rb` vor jedem interaktiven KI-Start eine graue Zeile: „Meldung aufs Handy, wenn <KI> länger gearbeitet hat und wartet (<gekürzte Adresse>).“ Das gilt für `rb start` und das Fortsetzen einer Sitzung, für Release, Vorschlagen und Ausarbeiten sowie für Design und Assets.

## Technische Umsetzung
- **Kern: `PhoneNotice` (`Sources/RelayboxCore/PhoneNotice.swift`)**
  - **Adresse:**
    - `isValidAddress` prüft die Form der Adresse.
    - `address(configFile:)` liest den Schlüssel `MELDUNG` aus der Konfigurationsdatei dieses Rechners. Eine ungültige Adresse zählt wie keine.
    - `shownAddress` kürzt die Adresse für die Anzeige.
  - **Hooks der Sitzung:**
    - `supports` gilt nur für `.posix` und nur für `claude` und `codex`.
    - `arguments(for:rb:)` baut die Argumente:
      - Claude Code bekommt `--settings` mit einem JSON aus `claudeSettings`. Es enthält drei Hooks nur für diese Sitzung: `UserPromptSubmit` ruft `rb melden start`, `Stop` ruft `rb melden fertig`, und `Notification` mit Matcher `permission_prompt` ruft `rb melden wartet`. Der Pfad zu `rb` steht in einfachen Anführungszeichen.
      - Codex bekommt `-c notify=["<rb>","melden","fertig"]`.
      - Der Programmpfad muss absolut sein und darf keine Anführungszeichen, Backslashes oder Steuerzeichen enthalten (`isSafeProgramPath`). Sonst gibt es keine Hooks.
  - **Umgebung:** `environment(drive:project:item:)` setzt drei Variablen:
    - `RELAYBOX_MELDUNG_ID`: eine neue UUID für den Zeitmesser,
    - `RELAYBOX_MELDUNG_TEXT`: „Projekt · V-Nr Titel“, höchstens 200 Zeichen,
    - `RELAYBOX_MELDUNG_KI`: die KI.
  - **Entscheidung:** `decide(_:storedStart:now:)` ist eine reine Funktion.
    - `start` setzt den Zeitmesser neu.
    - `fertig` meldet, wenn seit dem Start mindestens `minimumWork` (60 s) vergangen sind, und setzt den Zeitmesser neu.
    - `wartet` meldet nach derselben Regel und lässt den Zeitmesser stehen.
    - Ohne gespeicherten Start wird nie gemeldet.
  - **Zeitmesser:** Je Sitzung liegt eine Datei im Zustandsordner unter `meldungen/<ID>` (`timerFile`). Die ID muss die Form aus `SessionResume.isSessionID` haben. Geschrieben wird über `PoolFile.writeAtomically`.
  - **Senden:** `send(address:title:body:)` ruft `curl -fsS -m 10 -H "Title: …" --data-binary @- <Adresse>` über `Shell.run` auf, mit dem Text auf der Standardeingabe und 15 s Zeitgrenze. Das ist der ntfy-Stil: der Text als Inhalt, der Titel im Header `Title`. Im Kern gibt es dafür kein URLSession.
  - **Aufruf aus der Sitzung:** `handle(_:environment:configFile:stateDir:now:send:)` liest den Zeitmesser, entscheidet, speichert den neuen Start und sendet. Ohne ID oder Adresse tut es nichts. Es gibt nie etwas aus.
- **`rb` (`Sources/rb/RBMain.swift`):** `rb melden <start|fertig|wartet>` wird ganz am Anfang behandelt. Das ist noch vor der Hilfe, vor der Prüfung der Optionen und der Konfigurations-Variablen und vor dem Laden des Pools. Der Befehl ruft nur `PhoneNotice.handle` und endet immer mit 0. `rb meldungen`/`notices` geht an `WorkflowCommands.noticesCommand`.
- **Startstellen (`Sources/rb/WorkflowCommands.swift`):** `startExtras` ist die gemeinsame Startstelle aus V-4.
  - Ist eine Adresse eingetragen und unterstützt die KI Meldungen, holt sie den eigenen Programmpfad über `HostInfo.executablePath()`. Sie hängt die Hook-Argumente an, baut die Umgebung und schreibt den Zeitmesser sofort mit der Startzeit. Weil Codex keinen Start-Hook hat, zählt so die erste Runde ab dem Sitzungsstart.
  - `startExtras` wird aufgerufen von `launchAI` (auch über `resumeAI`), `releaseWithAI`, `proposeIdeas`, `elaborateItem`, `runDesign` und `runAsset`.
  - `noticesCommand` setzt und löscht den Wert über `RelayboxConfig.setFileValue` und schickt die Probe über `PhoneNotice.send`.
- **CLI-Beschreibung:** `CLICommands` und `CLIHelp` (`Sources/RelayboxCore/CLIArguments.swift`, `CLIHelp.swift`) enthalten `rb meldungen`. `isReadOnly` stuft ihn ein, und `carriesBacklogAfterwards` nimmt ihn aus.
- **Tests (`Tests/RelayboxCoreTests/RightsHandoverQuotaNoticeTests.swift`):**
  - `testNoticeAddressAndHooks` prüft die Adressen, das Hook-JSON für Claude, das `notify` für Codex, `agy`, Windows und unsichere Pfade.
  - `testNoticeOnlyAfterAMinuteOfWork` prüft die Minuten-Regel und die Texte.
  - `testHandleKeepsTheTimerAndSendsOnce` prüft den Zeitmesser im Temp-Ordner mit eingespritztem Sender, ohne Netz.
  - `testConfigValueIsWrittenAndRemoved` prüft, dass der Konfigurationswert geschrieben und entfernt wird.

## Betroffene Dateien
Nicht sicher zuordenbar – die Arbeit an diesem Vorhaben begann, bevor Relaybox den Ausgangsstand vermerkt hat.

- `Sources/RelayboxCore/PhoneNotice.swift` – Adresse, Hook-Argumente für Claude Code und Codex, Umgebung der Sitzung, Minuten-Regel, Zeitmesser und Senden per `curl`.
- `Sources/rb/RBMain.swift` – `rb melden …` ganz am Anfang ohne Pool und Ausgabe; leitet `rb meldungen` weiter.
- `Sources/rb/WorkflowCommands.swift` – Hooks und Umgebung in `startExtras` an allen interaktiven Startstellen sowie der Befehl `noticesCommand`.
- `Sources/RelayboxCore/CLIArguments.swift` – Befehl `meldungen`/`notices`, Einstufung als Lesebefehl und keine Übertragung danach.
- `Sources/RelayboxCore/CLIHelp.swift` – Zeile zu `rb meldungen` in `rb hilfe`.
- `README.md` – Abschnitt „Verbrauch der Abos und Meldungen aufs Handy“ und die Zeile in der Befehlsübersicht.
- `Tests/RelayboxCoreTests/RightsHandoverQuotaNoticeTests.swift` – Tests zu Adresse, Hooks, Minuten-Regel, Texten, Zeitmesser und Konfigurationswert.

## Prüfergebnisse
Keine Prüfung vermerkt.

## Abnahmekriterien
Keine.

## Offene Punkte
- Die Beschreibung nennt eine iOS-App und eine Meldung über den Pool. Im Repo gibt es keine iOS-App (`App/project.yml` enthält kein iOS-Ziel), und die Umsetzung geht bewusst nicht über den Pool. Ob damit die ursprüngliche Idee als erledigt gilt, ist nicht vermerkt.
- Es gibt keine Abnahmekriterien, keine Prüfergebnisse und keinen Verlauf. Mit welcher KI gebaut wurde, ist nicht vermerkt.
- **Antigravity, Copilot, Windows:** Mit Antigravity und Copilot gibt es keine Meldungen, weil kein Weg bekannt ist. Unter Windows gibt es ebenfalls keine, weil das Quoting der Hook-Shell dort nicht geprüft ist.
- **Codex:** Codex meldet nur „fertig“. Für Freigaben fehlt ein Hook, also auch die Meldung „wartet“.
- **Mac-App:** Die App startet KI-Sitzungen über das eingebettete `rb`, also sollten die Meldungen dort mitkommen. Belegt ist das nicht, und in der App gibt es keine eigene Einstellung oder Anzeige dafür.
- **Zeitmesser-Dateien:** Die Dateien unter `<Zustandsordner>/meldungen/` werden nirgends aufgeräumt. Je Sitzung mit Meldungen bleibt eine kleine Datei liegen.
- **Zustellung:** Ob eine Meldung ankommt, sieht man nur über `rb meldungen test`. Bei einem Fehler aus einer Sitzung heraus erfährt die Person nichts, weil der Hook stumm bleibt.
- **Geheimes Thema:** Die Adresse ist nur so geheim wie ihr Themenname. Relaybox setzt keine Anmeldung und keinen Token-Header.
- **Anpassen:** Die Mindestdauer von 60 Sekunden ist fest eingebaut und nicht einstellbar.
