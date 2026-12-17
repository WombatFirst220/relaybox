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

## Web-Seite

`rb-dienst start` öffnet zusätzlich eine kleine Web-Seite (ohne JavaScript, ohne fremde Dateien), über die man vom Handy aus Aufträge gibt. Sie ist nur für das eigene VPN (z. B. Tailscale) gedacht und so geschützt:

- **Lauschen:** nur auf diesem Rechner (`LAUSCHT="127.0.0.1:8787"`, Standard). Eine andere Adresse – z. B. `0.0.0.0` im Docker-Container – nimmt der Dienst nur mit `LAUSCHT_UEBERALL="ja"`; den Port dann nur auf der VPN-Adresse veröffentlichen.
- **Netze:** Anfragen kommen nur aus `ERLAUBTE_NETZE` an (Standard: dieser Rechner und die Tailscale-Bereiche `100.64.0.0/10`, `fd7a:115c:a1e0::/48`), sonst Status 403. `X-Forwarded-For` wird nie ausgewertet. Jede abgewiesene Adresse steht einmal im Terminal des Dienstes („Abgewiesen: 172.18.0.1 ist nicht in ERLAUBTE_NETZE“), die letzte zeigt `rb-dienst pruefen` („Zuletzt abgewiesen: …“).
- **Adresse:** Die Seite antwortet nur unter `ADRESSE`, `localhost` oder der Lausch-Adresse (sonst 421).
- **Zugangscode:** Anmelden mit dem Zugangscode (`rb-dienst zugangscode neu` erzeugt einen neuen und zeigt ihn einmal). Danach gilt eine Sitzung 12 Stunden (Cookie `rbd`, nur im Speicher des Dienstes). Nach 5 falschen Versuchen kann sich 30 Sekunden lang niemand anmelden, danach doppelt so lange, höchstens 15 Minuten. Ein neuer Zugangscode beendet sofort alle Sitzungen.
- **Formulare:** Jede Änderung geht nur per `POST`, mit dem versteckten Feld `csrf` der Sitzung, und nur, wenn der Browser die Seite selbst als Herkunft nennt (`Origin`, sonst `Referer`).
- **Protokoll:** `DATEN/zugriffe.log` – je Anfrage Zeit, Methode, Pfad ohne Abfrage-Teil, Status und Absender. Der Zugangscode und der Inhalt der Anmeldung stehen nie in einem Protokoll.

**Grenzen der Netz-Prüfung:** Hinter Docker mit Benutzer-Proxy, rootless Docker oder Docker Desktop sieht der Dienst als Absender die Adresse der Docker-Brücke (`172.x`) – mit der Vorgabe bekäme dann jeder 403. Dann das Brücken-Netz eintragen (z. B. `ERLAUBTE_NETZE="172.16.0.0/12"`) und den Port nur auf der VPN-Adresse veröffentlichen. Hinter `tailscale serve` ist jeder Absender `127.0.0.1` – die Liste prüft dort nichts; der Schutz sind dann Tailscale und der Zugangscode.

**Die Seiten** (eine Spalte, fürs Handy gemacht, hell und dunkel, ohne JavaScript):

- **Übersicht** (`/`): was gerade läuft („baut seit 12 Minuten“, „wird geprüft“ …), was aufs Bauen wartet und was zuletzt fertig wurde („geprüft ✓“, „zurückgegeben“, „ungeprüft“, „Fehler“, „abgebrochen“), je mit Verweis aufs Vorhaben und sein Protokoll. Lädt sich alle 20 Sekunden neu.
- **Neues Vorhaben** (`/neu`): Projekt, Titel, Beschreibung, Vorhaben oder Fehler, auf Wunsch gleich zum Bauen freigegeben. Zur Wahl stehen nur Projekte, in denen der Dienst bauen darf (in `PROJEKTE` und im Projekt erlaubt).
- **Vorhaben** (`/vorhaben/<Projekt>/<ID>`): Titel, Beschreibung, Abnahmekriterien, Verlauf und – je nach Stand – „Zum Bauen freigeben“, „Freigabe zurücknehmen“ oder „Bauen abbrechen“ (mit Rückfrage); dazu der Vorschlag zum Übernehmen und das Protokoll. Die Knöpfe schreiben dieselben Notizen wie `rb` und die App; bei gemeinsamem Backlog wird danach abgeglichen. Übernehmen gibt es hier nicht.
- **Protokoll** (`/protokoll/<Projekt>/<Lauf>`): die letzten 200 Zeilen von Bauen, Prüfen oder Ausliefern (nach einer Nachbesser-Runde die neueste), geschwärzt wie überall.
- **Dienst** (`/dienst`): Anmeldungen der KI-CLIs, ob der Pool-Ordner erreichbar ist, Fassung, die Projekte mit ihrer Bau- und Prüf-KI samt Modell (nur Anzeige), die Läufe von heute und die zuletzt abgewiesene Adresse.

**Einstellen lässt sich auf der Seite genau eines: die Tagesgrenze** (Seite „Dienst“, Formular „Tagesgrenze“). Der Server prüft die Eingabe (eine ganze Zahl von 0 bis 999 999, `0` = keine Grenze), schreibt nur die Zeile `LAEUFE_PRO_TAG` in `dienst.conf` und nimmt sie ab dem nächsten Vorhaben, ohne Neustart – genau wie `rb-dienst laeufe`. Wer den Zugangscode hat, kann sie also ändern. Alles andere aus `dienst.conf` (Projekte, Netze, Zeitgrenzen, `KOSTEN_MAX_USD`, Auslieferungs-Befehle) ist auf der Seite weder sichtbar noch änderbar.

## Einrichten

Folgt mit dem Dienst.

## Anmelden

Folgt mit dem Dienst.

## Erlauben und freigeben (`rb`, Cockpit)

Ob ein Dienst in einem Projekt bauen darf und womit, steht beim Projekt in `dienst.json` – `rb` schreibt nur diese Datei und die Notizen am Vorhaben, es startet nie einen Bau:

```
rb dienst                                   Dienste im Pool: was sie bauen, ob sie sich melden, Läufe heute
rb -p wetterstation dienst erlauben bauserver
rb -p wetterstation dienst zeigen           erlaubte Dienste, Bau- und Prüf-KI samt Modell und Herkunft, Ergebnis
rb -p wetterstation dienst ki bauen codex   KI des Dienstes (standard: die KI aus rb antriebe für das Projekt)
rb dienst modell wetterstation bauen opus   Modell des Dienstes (standard: das Modell aus rb antriebe)
rb -p wetterstation dienst ziel zweig       nur den Zweig hochladen (vorschlag: Vorschlag zum Übernehmen, Standard)
rb -p wetterstation dienst ausliefern an bauserver
rb freigeben V-12 [--dienst bauserver]      zum Bauen freigeben (--zurueck: zurücknehmen); die Stufe bleibt
rb dienst abbrechen V-12                    laufenden Bau abbrechen
```

Im Cockpit gibt `b` das gewählte Vorhaben frei oder nimmt die Freigabe zurück; die Liste zeigt `[freigegeben]`, `[Dienst baut]` und `[Dienst: Fehler]`. Baut der Dienst gerade an einem Vorhaben, fragen `rb start`, `rb <KI>` und `Enter` im Cockpit, ob man trotzdem selbst starten will. Prüfen muss im Dienst immer eine KI eines anderen Herstellers als die Bau-KI – `rb dienst ki pruefen` lehnt eine vom selben Hersteller ab. Auf dem Server muss das Projekt zusätzlich in `PROJEKTE` stehen. Die Tagesgrenze stellt nur der Server ein (`rb-dienst laeufe`, Web-Seite) – `rb` zeigt sie nur.

In der Mac-App steht dasselbe im Kontextmenü des Projekts unter „Relaybox-Dienst“ (je Dienst „Bauen auf „<Dienst>“ erlauben“ und „Nach bestandener Prüfung ausliefern“, dazu „Bauen mit“, „Prüfen mit“ und „Ergebnis“); die Karten zeigen „Zum Bauen freigegeben“, „Wird von „<Dienst>“ gebaut“ und „Fehler beim Bauen“, die Details eines Vorhabens „Zum Bauen freigeben“, „Freigabe zurücknehmen“ und „Bauen abbrechen“ (mit Rückfrage). Meldet sich ein erlaubter Dienst nicht mehr, steht das über dem Backlog des Projekts. Ohne Dienst im Pool zeigt die App nichts davon.

## Betrieb

`rb-dienst start` läuft im Vordergrund, bis er beendet wird. Alle 30 Sekunden sieht er nach, ob ein Vorhaben für ihn freigegeben ist, und baut immer nur eins zur selben Zeit:

1. **Vorbereiten:** eigene Arbeitskopie je Projekt unter `DATEN/arbeit/<Projekt>`, neuer Zweig `relaybox/dienst/<V-Nr>` vom Standardzweig.
2. **Bauen** mit der Bau-KI, ohne Rückfragen; der Dienst prüft danach selbst, ob wirklich etwas geändert und lokal committet wurde.
3. **Prüfen** mit einer KI eines anderen Herstellers; gibt sie das Ergebnis zurück, bessert die Bau-KI nach (`NACHBESSERN`, Standard 1 Runde).
4. **Hochladen:** nur der eigene Zweig `relaybox/dienst/…`, nie mit `--force`, nie der Standardzweig. Bei bestandener Prüfung, einem GitHub-Repo, `ziel: vorschlag` in `dienst.json` und angemeldetem `gh` legt der Dienst einen **Vorschlag zum Übernehmen** an (Titel `<V-Nr>: <Titel>`, darin Beschreibung, Abnahmekriterien und die Zusammenfassung der Prüfung). Sonst bleibt es beim Zweig – für TFS/Azure DevOps Server genügt das.
5. **Abschluss:** `[dienst:fertig:<Dienst>] Zweig … hochgeladen.` am Vorhaben, die Lauf-Datei im Pool verschwindet, die Arbeitskopie geht zurück auf den Standardzweig. Das Vorhaben bleibt in „Bauen“ – übernehmen und „Fertig“ setzen tut ein Mensch.
6. **Ausliefern** (freiwillig, Standard aus): nur wenn das Projekt es für diesen Dienst einschaltet (Schalter `ausliefern` in `dienst.json`), auf dem Server ein Befehl für das Projekt steht und die Prüfung **bestanden** ist. Der Befehl steht nur in der lokalen Konfiguration des Servers, nie im Pool oder Repo:

   ```
   PROJEKT.wetterstation.AUSLIEFERN="./deploy.sh staging"
   ```

   Er läuft mit `/bin/sh -c` in der Arbeitskopie auf dem geprüften Zweig – also vom **noch nicht übernommenen** Stand; gedacht für Test- oder Vorschau-Umgebungen. Zeitgrenze `ZEIT_AUSLIEFERN_MIN` (Standard 15), Protokoll `ausliefern.log`. Ergebnis am Vorhaben: `[dienst:ausgeliefert:<Dienst>] Ausgeliefert vom Zweig … (noch nicht übernommen).` oder `[dienst:ausliefern-fehler:<Dienst>] Der Befehl endete mit Code <n>.` – ein Fehlschlag macht den Bau nicht ungeschehen, der Zweig bleibt hochgeladen. Ist der Schalter an, aber auf dem Server kein Befehl hinterlegt, steht am Vorhaben `[dienst:fehler:<Dienst>] Ausliefern ist für <Projekt> eingeschaltet, aber auf „<Dienst>“ ist kein Befehl hinterlegt.` Ein Befehl, der in `dienst.json` steht, wird nie ausgeführt – dort gilt nur der Schalter. Ausgeliefert wird nie ohne bestandene Prüfung und nie von selbst ein zweites Mal; ein Abbruch am Vorhaben beendet ein begonnenes Ausliefern nicht – stand er schon vorher da, beginnt keins mehr („Das Ausliefern entfiel, weil der Abbruch angefordert wurde.“). Wird der Dienst während des Auslieferns beendet, endet auch der Befehl: „Das Ausliefern wurde unterbrochen und nicht wiederholt.“

   **Umgebung des Befehls:** die Umgebung des Dienstes samt seiner Umgebungsdatei (dort stehen die Zugänge fürs Ausliefern), ohne alle `RELAYBOX_DIENST_*`-Variablen, dazu `RELAYBOX_PROJEKT`, `RELAYBOX_VORHABEN` (z. B. `V-12`), `RELAYBOX_ZWEIG` und `RELAYBOX_COMMIT`. Der Befehl sieht damit auch die API-Schlüssel der KI-CLIs, wenn sie in derselben Umgebungsdatei stehen – gib im Befehl nur weiter, was das Ausliefern braucht. Was der Befehl in der Arbeitskopie anlegt (Build-Ordner und Ähnliches), sollte git ignorieren (`.gitignore`); sonst hält der nächste Lauf es für einen alten Zwischenstand und sichert es.

Kann der Dienst ein Ergebnis nicht in den Pool schreiben (der Pool ist umgezogen oder gerade nicht lesbar), merkt er es sich im Lauf-Tagebuch und trägt es beim nächsten Durchgang nach – mit der Zeit, zu der es geschah.

**Vor jedem Lauf** fragt der Dienst, ob die Bau-KI noch angemeldet ist. Ist sie es nicht, baut er nicht und schreibt an das Vorhaben `[dienst:fehler:<Dienst>] <KI> ist auf „<Dienst>“ nicht mehr angemeldet.` – nach `rb-dienst anmelden <KI>` gibt man es neu frei. Ist der Pool-Ordner gerade nicht erreichbar (oder umgezogen), beginnt kein neuer Lauf; das steht einmal im Protokoll des Terminals und als letzter Fehler im Lebenszeichen.

**Zeitgrenzen:** Bauen höchstens `ZEIT_BAUEN_MIN` Minuten (Standard 60), Prüfen höchstens `ZEIT_PRUEFEN_MIN` (Standard 20), Ausliefern höchstens `ZEIT_AUSLIEFERN_MIN` (Standard 15). Wird es länger, beendet der Dienst die KI, sichert den Zwischenstand und schreibt z. B. `[dienst:fehler:<Dienst>] Das Bauen hat länger als 60 Minuten gedauert und wurde beendet. Der Zwischenstand ist gesichert.`

**Abbrechen:** Während eines Laufs liest der Dienst das Vorhaben alle 30 Sekunden. Steht dort ein Abbruch (`[dienst:stopp:<Dienst>]` – aus `rb`, der App oder der Web-Seite), beendet er die KI samt allem, was sie gestartet hat, sichert den Zwischenstand und schreibt `[dienst:abgebrochen:<Dienst>] Bauen abgebrochen. Der Zwischenstand ist gesichert (…).` – in der Klammer steht, wo er liegt: auf dem Server unter `refs/relaybox/<Dienst>/…`, oder – wenn der Server keine eigenen Refs annimmt oder nicht erreichbar ist – nur auf dem Rechner des Dienstes im lokalen Zweig `relaybox/dienst/rettung-<Zeit>`. Hochgeladen wird dann nichts.

**Beenden und Neustart:** `SIGTERM` (Dienst-Verwaltung, `docker stop`) oder Strg-C beenden den Dienst sauber: eine laufende KI wird beendet, der Zwischenstand gesichert, die Lauf-Datei bleibt mit „wartet“ und einem Versuch mehr stehen; der Dienst endet mit 0. Beim nächsten Start nimmt er solche Läufe zuerst auf – auch nach einem Absturz:

- stand der Lauf in „vorbereiten“, „bauen“ oder „prüfen“, wird der Zwischenstand gesichert und der Lauf **einmal** von vorn begonnen; wird auch dieser zweite Versuch unterbrochen, endet er mit `[dienst:fehler:<Dienst>] Der Bau wurde zweimal unterbrochen. Der Zwischenstand ist gesichert.` und wird ohne neue Freigabe nicht wiederholt;
- „hochladen“ wird wiederholt (der Zweig ist schon committet);
- „ausliefern“ wird **nie** von selbst wiederholt: `[dienst:ausliefern-fehler:<Dienst>] Das Ausliefern wurde unterbrochen und nicht wiederholt.`

**Protokolle** bleiben auf dem Server, nie im Pool: `DATEN/protokolle/<Projekt>/<Lauf>/` mit `lauf.json` (Tagebuch des Laufs), `bauen.log` und `pruefen.log` (bei Nachbesserungen `bauen-2.log` …). Was davon in Notizen, im Vorschlag zum Übernehmen oder im Tagebuch landet, wird vorher **geschwärzt**: bekannte Schlüsselmuster (`sk-…`, `sk-ant-…`, `ghp_…` und die anderen GitHub-Token, `github_pat_…`, `AIza…`), die Werte von Umgebungsvariablen des Dienstes, deren Name ein Geheimnis nennt (`…KEY`, `…TOKEN`, `…SECRET`, `…PASSWORD` – also auch die aus der Umgebungsdatei des Dienstes), und der Zugangscode; Steuerzeichen fallen weg. Die ganzen Protokolle selbst werden nicht geschwärzt – sie liegen nur im Daten-Ordner (Rechte 0700). Protokolle älter als 30 Tage räumt der Dienst weg, ebenso die ältesten, sobald alle zusammen mehr als 500 MB belegen.

## Störungen

Folgt mit dem Dienst.
