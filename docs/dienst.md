# Relaybox-Dienst (`rb-dienst`) – optional

> **Stand:** Gerüst. Der Dienst entsteht gerade; die Abschnitte unten werden mit ihm gefüllt. Bis dahin gilt, was unter „Was ist der Dienst?“ steht.

## Was ist der Dienst?

`rb` und die Mac-App starten KI-Sitzungen nur, wenn du sie auslöst, und immer im Vordergrund – sie bauen nie von selbst. Wer möchte, dass freigegebene Vorhaben ohne eigenes Zutun gebaut werden, kann zusätzlich den **Relaybox-Dienst** betreiben:

- ein **getrenntes, freiwilliges Programm** (`rb-dienst`), nicht Teil von `rb` und nicht der App;
- läuft auf einem Server deiner Wahl (zum Beispiel in einem Linux-Container);
- ist **nur ein weiterer Rechner am Pool** – die Rechner sprechen nicht miteinander, auch nicht mit dem Dienst;
- baut nur in Projekten, die es **ausdrücklich erlauben**, und nur Vorhaben, die jemand dafür freigegeben hat;
- lässt das Ergebnis von einer KI eines **anderen Herstellers** prüfen (die Kreuz-Prüfung gilt auch hier), lädt einen eigenen Zweig hoch und übernimmt nie selbst – „Fertig“ setzt ein Mensch.

`rb` und die App zeigen den Zustand des Dienstes an, mehr nicht.

## Sicherheit

Wird mit dem Dienst ausführlich beschrieben. Schon jetzt gilt: Wer Vorhaben in einem erlaubten Projekt schreiben darf, lässt Code auf dem Server laufen. Die KI läuft als Benutzer des Dienstes und kann alles lesen, was dieser Benutzer lesen kann.

**KI und Modell im Dienst.** Der Dienst baut, prüft und dokumentiert mit der KI und dem Modell, die für die Rolle gelten – in dieser Reihenfolge: was beim Projekt für den Dienst eingestellt ist (`dienst.json`), dann die KI-Rollen und Modelle des Projekts im Pool des Dienstes, dann die Einstellung für alle Projekte, sonst der Standard der KI. Copilot baut im Dienst nie, und geprüft wird immer von einer KI eines anderen Herstellers. Weil `dienst.json` bei einem gemeinsamen Backlog jeder mit Schreibrecht ändern kann, legt der Betreiber in der lokalen Konfiguration des Servers fest, welche Modelle der Dienst überhaupt einer KI mitgeben darf:

```
MODELLE_ERLAUBT="sonnet,opus"    # Komma-Liste genauer Namen; leer = jedes
```

Steht dort etwas und ist für einen Lauf ein anderes Modell eingestellt, beginnt der Lauf nicht – das Vorhaben bekommt die Notiz „Das Modell „…“ ist auf diesem Dienst nicht erlaubt.“ Ohne eingestelltes Modell läuft die KI mit ihrem eigenen Standard; das ist immer erlaubt.

## Einrichten

Folgt mit dem Dienst.

## Anmelden

Folgt mit dem Dienst.

## Betrieb

`rb-dienst start` läuft im Vordergrund, bis er beendet wird. Alle 30 Sekunden sieht er nach, ob ein Vorhaben für ihn freigegeben ist, und baut immer nur eins zur selben Zeit:

1. **Vorbereiten:** eigene Arbeitskopie je Projekt unter `DATEN/arbeit/<Projekt>`, neuer Zweig `relaybox/dienst/<V-Nr>` vom Standardzweig.
2. **Bauen** mit der Bau-KI, ohne Rückfragen; der Dienst prüft danach selbst, ob wirklich etwas geändert und lokal committet wurde.
3. **Prüfen** mit einer KI eines anderen Herstellers; gibt sie das Ergebnis zurück, bessert die Bau-KI nach (`NACHBESSERN`, Standard 1 Runde).
4. **Hochladen:** nur der eigene Zweig `relaybox/dienst/…`, nie mit `--force`, nie der Standardzweig. Bei bestandener Prüfung, einem GitHub-Repo, `ziel: vorschlag` in `dienst.json` und angemeldetem `gh` legt der Dienst einen **Vorschlag zum Übernehmen** an (Titel `<V-Nr>: <Titel>`, darin Beschreibung, Abnahmekriterien und die Zusammenfassung der Prüfung). Sonst bleibt es beim Zweig – für TFS/Azure DevOps Server genügt das.
5. **Abschluss:** `[dienst:fertig:<Dienst>] Zweig … hochgeladen.` am Vorhaben, die Lauf-Datei im Pool verschwindet, die Arbeitskopie geht zurück auf den Standardzweig. Das Vorhaben bleibt in „Bauen“ – übernehmen und „Fertig“ setzen tut ein Mensch.

Kann der Dienst ein Ergebnis nicht in den Pool schreiben (der Pool ist umgezogen oder gerade nicht lesbar), merkt er es sich im Lauf-Tagebuch und trägt es beim nächsten Durchgang nach – mit der Zeit, zu der es geschah.

**Vor jedem Lauf** fragt der Dienst, ob die Bau-KI noch angemeldet ist. Ist sie es nicht, baut er nicht und schreibt an das Vorhaben `[dienst:fehler:<Dienst>] <KI> ist auf „<Dienst>“ nicht mehr angemeldet.` – nach `rb-dienst anmelden <KI>` gibt man es neu frei. Ist der Pool-Ordner gerade nicht erreichbar (oder umgezogen), beginnt kein neuer Lauf; das steht einmal im Protokoll des Terminals und als letzter Fehler im Lebenszeichen.

**Zeitgrenzen:** Bauen höchstens `ZEIT_BAUEN_MIN` Minuten (Standard 60), Prüfen höchstens `ZEIT_PRUEFEN_MIN` (Standard 20). Wird es länger, beendet der Dienst die KI, sichert den Zwischenstand und schreibt z. B. `[dienst:fehler:<Dienst>] Das Bauen hat länger als 60 Minuten gedauert und wurde beendet. Der Zwischenstand ist gesichert.`

**Abbrechen:** Während eines Laufs liest der Dienst das Vorhaben alle 30 Sekunden. Steht dort ein Abbruch (`[dienst:stopp:<Dienst>]` – aus `rb`, der App oder der Web-Seite), beendet er die KI samt allem, was sie gestartet hat, sichert den Zwischenstand und schreibt `[dienst:abgebrochen:<Dienst>] Bauen abgebrochen. Der Zwischenstand ist gesichert (…).` – in der Klammer steht, wo er liegt: auf dem Server unter `refs/relaybox/<Dienst>/…`, oder – wenn der Server keine eigenen Refs annimmt oder nicht erreichbar ist – nur auf dem Rechner des Dienstes im lokalen Zweig `relaybox/dienst/rettung-<Zeit>`. Hochgeladen wird dann nichts.

**Beenden und Neustart:** `SIGTERM` (Dienst-Verwaltung, `docker stop`) oder Strg-C beenden den Dienst sauber: eine laufende KI wird beendet, der Zwischenstand gesichert, die Lauf-Datei bleibt mit „wartet“ und einem Versuch mehr stehen; der Dienst endet mit 0. Beim nächsten Start nimmt er solche Läufe zuerst auf – auch nach einem Absturz:

- stand der Lauf in „vorbereiten“, „bauen“ oder „prüfen“, wird der Zwischenstand gesichert und der Lauf **einmal** von vorn begonnen; wird auch dieser zweite Versuch unterbrochen, endet er mit `[dienst:fehler:<Dienst>] Der Bau wurde zweimal unterbrochen. Der Zwischenstand ist gesichert.` und wird ohne neue Freigabe nicht wiederholt;
- „hochladen“ wird wiederholt (der Zweig ist schon committet);
- „ausliefern“ wird **nie** von selbst wiederholt: `[dienst:ausliefern-fehler:<Dienst>] Das Ausliefern wurde unterbrochen und nicht wiederholt.`

**Protokolle** bleiben auf dem Server, nie im Pool: `DATEN/protokolle/<Projekt>/<Lauf>/` mit `lauf.json` (Tagebuch des Laufs), `bauen.log` und `pruefen.log` (bei Nachbesserungen `bauen-2.log` …). Was davon in Notizen, im Vorschlag zum Übernehmen oder im Tagebuch landet, wird vorher **geschwärzt**: bekannte Schlüsselmuster (`sk-…`, `sk-ant-…`, `ghp_…` und die anderen GitHub-Token, `github_pat_…`, `AIza…`), die Werte von Umgebungsvariablen des Dienstes, deren Name ein Geheimnis nennt (`…KEY`, `…TOKEN`, `…SECRET`, `…PASSWORD` – also auch die aus der Umgebungsdatei des Dienstes), und der Zugangscode; Steuerzeichen fallen weg. Die ganzen Protokolle selbst werden nicht geschwärzt – sie liegen nur im Daten-Ordner (Rechte 0700). Protokolle älter als 30 Tage räumt der Dienst weg, ebenso die ältesten, sobald alle zusammen mehr als 500 MB belegen.

## Störungen

Folgt mit dem Dienst.
