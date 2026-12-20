# Relaybox

**Dein Cockpit für KI-Terminals, Projekt-Backlogs und Git-Stand über alle deine Rechner (macOS, Linux & Windows).**

Webseite: [relaybox.elchkram.de](https://relaybox.elchkram.de) · Releases: [GitHub Releases](https://github.com/WombatFirst220/relaybox/releases)

Relaybox verbindet ein natives Zwei-Spalten-Terminal-Cockpit (`rb`) mit einer schlanken Mac-App (1:1 Spiegel der CLI).

- **Kein zentraler Server, keine Rechner-Kopplung:** Deine Macs, Linux- und Windows-Rechner müssen sich nicht gegenseitig kennen, brauchen kein SSH und kein Tailscale. Der Code reist sauber über Git (`refs/relaybox/<Rechner>/<Branch>`), dein Backlog über deinen eigenen Sync-Ordner (kDrive, Nextcloud, Syncthing, Dropbox oder iCloud Drive) – oder, je Projekt einstellbar, über einen eigenen Zweig im Projekt-Repo, damit ein Team dasselbe Backlog führt (siehe [Im Team arbeiten](#im-team-arbeiten-gemeinsames-backlog)). Auch der freiwillige Relaybox-Dienst ist nur ein weiterer Rechner am Pool; die Rechner sprechen nicht miteinander.
- **Kein Hintergrund-Bauen in `rb` und der App:** Beide starten KI-Sitzungen nur auf deine Auslösung und im Vordergrund. Selbstständiges Bauen gibt es nur mit dem getrennten, freiwilligen Programm `rb-dienst` auf einem Server deiner Wahl – und nur für Projekte, die es ausdrücklich erlauben. `rb` und die App zeigen dessen Zustand, mehr nicht (siehe [docs/dienst.md](docs/dienst.md)). Du steuerst deine KI-Sitzungen selbst (Claude Code, ChatGPT Codex, Antigravity/Gemini, GitHub Copilot). Ein Druck auf `Enter` startet die gewählte KI direkt im Projektordner (inkl. `.relaybox/backlog.md`) und kehrt danach automatisch zu `rb` zurück.
- **Harte Qualitäts- & Antriebsregeln:**
  - **Kreuz-Prüfung:** Eine fertige Umsetzung wird immer von einer Zweit-KI eines **anderen Herstellers** geprüft (mit Claude gebaut → nur Codex oder Gemini/Antigravity dürfen prüfen). GitHub Copilot kann je nach Einstellung mit Modellen mehrerer Hersteller laufen (u. a. Anthropic, OpenAI, Google). Relaybox kann das gewählte Modell nicht sehen und behandelt Copilot deshalb vorsichtig: Copilot prüft nie fremde Arbeit, und für mit Copilot Gebautes verlangt `rb pruefen` die Angabe, mit welchem Hersteller gebaut wurde (`--entwickelt-mit claude|codex|agy`), bevor es einen Prüfer eines anderen Herstellers zulässt. Hat Relaybox Copilot selbst mit einem Modell gestartet, dessen Hersteller der Name eindeutig nennt (`claude…`, `gpt…`, `o3`, `gemini…`), steht dieser Hersteller an der Notiz: `rb pruefen` schlägt ihn vor und fragt nur, ob das Modell in der Sitzung gewechselt wurde (in Copilot geht das, Relaybox sieht es nicht). Bis dahin – und ohne Terminal – zählt dieser Hersteller zusätzlich zu den vorsichtig angenommenen; ein Gemini-Modell hält so auch Antigravity vom Prüfen ab. Antigravity (`agy`) bietet auch Claude-Modelle an: Hat Relaybox es mit einem Modell gestartet, dessen Hersteller der Name nennt (`claude…`, `gpt…`), zählt es für die Kreuz-Prüfung auch als dieser Hersteller – beim Bauen wie beim Prüfen („Antigravity läuft hier mit einem Claude-Modell und darf deshalb keine Arbeit von Claude prüfen.“); ohne eingetragenes Modell zählt es als Google, denn was in agy selbst eingestellt ist, sieht Relaybox nicht. Die Kreuz-Prüfung rechnet immer mit den KIs, die im Projekt gelten (siehe [Welche KI, welches Modell?](#welche-ki-welches-modell)). Auch eine Design-Sitzung an einem Vorhaben (`rb design V-3`) zählt dabei als Bauen: Nach einer Sitzung mit Claude Design prüft nicht Claude Code.
  - **Design & Bilder:** UI-Entwürfe und Bilder laufen über GPT (Codex), Gemini (Antigravity) oder Claude Design (der Befehl `/design` in Claude Code) – nie über eine gewöhnliche Claude-Code-Sitzung (siehe [Claude Design – Voraussetzungen](#claude-design--voraussetzungen)).
- **Veröffentlichen per KI-Übergabe:** `rb release [Version]` (oder `R` im Cockpit / Knopf in der Mac-App) übergibt den gesamten Release-Prozess direkt an deine gewählte KI-Sitzung im Projektordner.

---

## Schnellstart

### macOS (App + `rb` CLI)
Voraussetzung: macOS 15 oder neuer, `git` und mindestens eine KI-CLI (`claude`, `codex`, `agy` oder `copilot`). Für das Archivieren zusätzlich `gh` (GitHub CLI).

1. Mit [Homebrew](https://brew.sh):
   ```bash
   brew tap wombatfirst220/relaybox
   brew trust wombatfirst220/relaybox
   brew install --cask relaybox
   ```
   Das legt `Relaybox.app` nach `/Programme` und `rb` in den Suchpfad (`brew trust` verlangt Homebrew für jeden Tap außerhalb der offiziellen Sammlung). Ohne Homebrew: die aktuelle `Relaybox-x.y.z.zip` von den [GitHub Releases](https://github.com/WombatFirst220/relaybox/releases) laden und `Relaybox.app` nach `/Programme` ziehen.
2. Öffne `Relaybox.app`, wähle deinen Sync-Ordner (z. B. kDrive, Nextcloud, Syncthing oder iCloud Drive) und klicke unter **Einstellungen › KI & Terminal** auf **`rb` in ~/.local/bin installieren**. Liegt `~/.local/bin` noch nicht in deinem `PATH`, ergänze in `~/.zshrc`: `export PATH="$HOME/.local/bin:$PATH"`.
3. KI-Sitzungen öffnet die App in Terminal; ein anderes Terminal-Programm (z. B. iTerm2) wählst du unter **Einstellungen › KI & Terminal › Sitzungen öffnen in**.

### Linux (Terminal-Cockpit `rb`)
Voraussetzung: Swift-6-Toolchain ([swift.org/install/linux](https://www.swift.org/install/linux/)), `git` und mindestens eine KI-CLI. Optional: `gh` (GitHub CLI) für `rb archivieren`/`rb archiv`, `wl-clipboard` (Wayland) oder `xclip` (X11) für Bilder aus der Zwischenablage.
```bash
git clone https://github.com/WombatFirst220/relaybox.git
cd relaybox
./scripts/install-linux.sh
rb pool                 # zeigt erkannte Sync-Ordner und den passenden Befehl
rb pool setzen <dein Sync-Ordner>/Relaybox-Pool
rb
```
Meldet das Skript, dass `~/.local/bin` nicht im Suchpfad liegt, erst die dort gezeigten Zeilen ausführen (dauerhaft und für dieses Terminal). Projekte erwartet `rb` unter `~/Developer` (dorthin klont `rb sync`); ändern mit `rb pool projekte <Ordner>`. **Aktualisieren:** im Klon `git pull`, dann `./scripts/install-linux.sh` erneut.

### Windows (Terminal-Cockpit `rb`)
Voraussetzung: Windows 11 oder Windows 10 (22H2), `git` ([Git for Windows](https://git-scm.com/download/win)) und mindestens eine KI-CLI. Optional: `gh` (GitHub CLI) für `rb archivieren`/`rb archiv`. Empfohlen: Windows Terminal.

Installieren (PowerShell):
```powershell
irm https://raw.githubusercontent.com/WombatFirst220/relaybox/main/scripts/install-windows.ps1 | iex
```
Danach ein neues Terminal öffnen und `rb pool` starten. **Wichtig:** Den Pool-Ordner im Explorer auf „Immer auf diesem Gerät behalten“ stellen (siehe [Pool-Ordner immer lokal halten](#wo-liegt-was)). Eine Windows-App gibt es nicht.

- Das Skript legt `rb.exe` mit den Bibliotheken der Swift-Laufzeit nach `%LOCALAPPDATA%\Programs\Relaybox` und trägt diesen Ordner mit `rb install` in den Suchpfad (PATH) deines Kontos ein. Projekte erwartet `rb` unter `%USERPROFILE%\Developer`; ändern mit `rb pool projekte <Ordner>`.
- `rb.exe` ist nicht signiert. Das Installationsskript lädt die ZIP selbst – so kommt keine Warnung des Browsers dazwischen.
- **KI-CLIs als `.exe` installieren** (Installationsprogramm des Herstellers oder winget), nicht per npm: Eine über npm installierte KI liegt nur als Skript-Verknüpfung (`.cmd`) vor, und der kann `rb` keinen Auftrag sicher übergeben – ohne Auftrag startet sie trotzdem.
- Lange Pfade in git einschalten (einmal): `git config --global core.longpaths true`.
- **Git Bash** zeigt kein Cockpit (ihr Fenster meldet sich nicht als Terminal) – das Cockpit läuft in Windows Terminal, PowerShell oder der Eingabeaufforderung.
- Wer in **WSL** arbeitet, nimmt dort das Linux-Programm (siehe oben).
- **Aktualisieren:** das Installationsskript erneut ausführen (vorher alle Fenster mit `rb` schließen). Aus einem Klon geht es auch ohne Download: `powershell -ExecutionPolicy Bypass -File scripts\install-windows.ps1 -AusQuelle` (braucht Swift 6.2).

---

## Wichtigste Befehle (`rb`)

```text
rb                              Cockpit mit Projekten & Backlog; ? zeigt dort alle Tasten
rb <Projekt>                    Cockpit direkt in einem Projekt öffnen
rb -p <Projekt> <Befehl>        Befehl für ein Projekt ausführen (sonst gilt der aktuelle Ordner)
rb hilfe                        Alle Befehle und Optionen
rb <Befehl> --help              Kurzhilfe zu einem Befehl

rb sync [Projekt|--alle]        Neuesten Stand holen (auch gesicherte Arbeit desselben Branches)
rb park [Projekt|--alle]        Offene Arbeit für die anderen Rechner sichern
rb status                       Alle Projekte: Branch, geänderte Dateien, Stand, offene Vorhaben

rb ideen [--alle]               Offene Vorhaben des Projekts (--alle: alle Projekte und Eingang)
rb neu "Titel" [-d "Text"]      Neue Idee anlegen (Bug: rb bug "Titel")
rb show <V-Nr>                  Beschreibung, Kriterien, Anhänge & Prüfergebnis anzeigen
rb kriterium <V-Nr> […]         Abnahmekriterien zeigen, anlegen (neu), abhaken (ab), entfernen
rb uebergabe <V-Nr> ["Text"]    Übergabe-Notiz zeigen oder festhalten (Stand · offen · nächste Schritte)
rb fertig <V-Nr> […]            Vorhaben als Fertig markieren (auch mehrere: rb fertig V-3 V-4)
rb zuordnen <V-Nr> <Projekt>    Idee aus dem Eingang einem Projekt geben

rb start [V-Nr|"Auftrag"]       KI auswählen und im Projektordner starten
rb claude|codex|agy|copilot [V-Nr|"Auftrag"]
                                Diese KI direkt starten (danach zurück in rb); baut gerade jemand
                                anderes am Vorhaben, fragt rb vorher (--trotzdem: ohne Frage)
rb weiter <V-Nr>                Letzte KI-Sitzung des Vorhabens auf diesem Rechner fortsetzen
rb verbrauch                    Was von den KI-Abos noch übrig ist (so, wie es die KIs hier melden)
rb meldungen [an <Adresse>|aus|test]
                                Meldung aufs Handy, wenn eine KI länger gearbeitet hat und wartet
rb vorschlagen                  KI schlägt Ideen fürs Backlog vor
rb ausarbeiten <V-Nr>           Idee ausarbeiten, ggf. in Feature + Vorhaben teilen
rb pruefen [V-Nr] [--auto]      Zweit-KI eines anderen Herstellers prüft die Änderungen
                                (--auto: bei bestandener Prüfung gleich als Fertig markieren; ohne Terminal
                                wird nie ungefragt abgeschlossen)
                                (Tests nur, wenn die KI dort Befehle ausführen darf – sonst sagt sie es)
                                Die Prüf-KI muss den Ordner nennen, in dem sie gearbeitet hat; passt er nicht
                                zum Projekt, zählt die Prüfung nicht.
rb doku                         Doku des Projekts: was dokumentiert ist, was fehlt oder veraltet ist (ohne KI)
rb doku <V-Nr|F-Nr> [--neu]     Doku von der Doku-KI schreiben lassen (F-Nr: Überblick des Features;
                                --neu: auch eine von Hand geänderte Doku ohne Rückfrage neu schreiben)
rb doku zeigen <V-Nr|F-Nr>      Doku im Terminal anzeigen
rb doku auffrischen             Feature-Dokus ohne KI auf den Stand ihrer Vorhaben bringen
rb doku ordner <Ordner>         Ordner der Doku im Projekt (Standard docs; gilt für alle, die am Projekt arbeiten)
rb doku wann fragen|immer|nie   Was nach bestandener Prüfung geschieht (gilt nur für dich)
rb design <V-Nr>                UI-Entwurf erstellen (codex, agy oder claude-design)
rb bild "Beschreibung"          Bild/Asset erstellen (codex, agy oder claude-design)
rb release [Version]            Neue Fassung veröffentlichen (die KI übernimmt den Ablauf)

rb projekt add [Pfad]           Git-Projekt in Relaybox aufnehmen
rb projekt entfernen <Projekt>  Projekt aus Relaybox nehmen (Ordner und Backlog bleiben)
rb projekt backlog [Projekt]    Zeigen, wo das Backlog liegt (privat im Pool | gemeinsam im Projekt-Repo)
rb projekt backlog <Projekt> gemeinsam
                                Backlog im Projekt-Repo führen – für alle, die daran arbeiten
rb projekt backlog <Projekt> privat
                                Backlog wieder nur im eigenen Pool führen
rb kategorie                    Kategorien der Seitenleiste und ihre Projekte zeigen
rb kategorie neu <Name>         Kategorie anlegen (rb kategorie entfernen <Name>: wieder entfernen, Projekte bleiben)
rb kategorie <Projekt> [Name]   Projekt in eine Kategorie legen (ohne Name: herausnehmen) – für alle Rechner
rb pool                         Pool-Ordner und Projekte-Ordner anzeigen
rb pool setzen <Pfad> [--projekte <Ordner>]
                                Diesen Rechner mit einem Pool verbinden
rb pool projekte <Ordner>       Ordner, in dem die Projekte auf diesem Rechner liegen
rb pool umziehen <Zielpfad>     Pool in einen neuen Sync-Ordner umziehen
rb pool importieren <Pfad>      Älteren roam/Signalbox-Pool einmalig übernehmen (der alte bleibt unverändert)
rb pool laden                   Dateien laden lassen, die nur online liegen (je Datei ein eigener Lesevorgang)
rb rechner [Name]               Namen dieses Rechners zeigen oder ändern (gesicherte Stände ziehen mit um)
rb antriebe [-p <Projekt>]      KI, Modell und Rechte je Rolle & Regeln anzeigen (-p: was in einem Projekt gilt)
rb antriebe setzen <Rolle> <KI> [-p <Projekt>]
                                KI je Rolle (-p: nur für ein Projekt; wie-alle: dort wieder wie alle)
                                Rolle: bauen|planen|pruefen · KI: claude|codex|agy|copilot
                                design: codex|agy|claude-design · doku: claude|codex|agy|bau-ki
rb antriebe modell <Rolle> <Modell|standard|wie-alle> [--ki <KI>] [-p <Projekt>]
                                Modell je Rolle (standard: das Modell, das in der KI eingestellt ist)
rb antriebe modelle [<KI>]      Vorschläge für Modellnamen je KI (agy: auch die Liste von agy selbst)
rb antriebe rechte <Rolle> <standard|lesen|aenderungen|voll|wie-alle> [-p <Projekt>]
                                Wie viel die KI einer Rolle (bauen, planen, design) ohne Rückfrage darf
rb antriebe setzen auto-merge|pruef-befehle an|aus
                                Nach bestandener Prüfung gleich als Fertig markieren ·
                                Prüf-KI darf Befehle (z. B. Tests) ausführen
rb install                      rb in den Suchpfad bringen (macOS: Verknüpfung, Linux: Kopie, Windows: PATH-Eintrag)
rb update                       Nachsehen, ob es eine neuere Fassung gibt

rb dienst                       Relaybox-Dienste im Pool: was sie bauen, ob sie sich melden, Läufe heute
rb dienst zeigen                Was im Projekt für den Dienst gilt: erlaubte Dienste, KI, Modell, Ergebnis
rb dienst erlauben <Dienst>     Dem Dienst das Bauen im Projekt erlauben (rb dienst sperren <Dienst>: wieder verbieten)
rb dienst ausliefern an|aus <Dienst>
                                Nach bestandener Prüfung den Befehl ausführen lassen, der auf dem Server hinterlegt ist
rb dienst ki bauen|pruefen|doku <KI|standard>
                                KI des Dienstes im Projekt (standard: die KI aus rb antriebe für das Projekt)
rb dienst modell <Projekt> bauen|pruefen|doku <Modell|standard>
                                Modell des Dienstes im Projekt (standard: das Modell aus rb antriebe)
rb dienst doku an|aus           Nach bestandener Prüfung die Doku schreiben lassen (Standard: an)
rb dienst ziel vorschlag|zweig  Vorschlag zum Übernehmen anlegen oder nur den Zweig hochladen
rb dienst abbrechen <V-Nr>      Laufenden Bau abbrechen (der Dienst sichert den Zwischenstand)
rb freigeben <V-Nr> [--dienst <Name>]
                                Zum Bauen freigeben (--zurueck: Freigabe zurücknehmen; die Stufe bleibt)

rb archivieren <Projekt> [--ja]
                                Projekt archivieren (fragt vorher nach, außer mit --ja)
rb archiv                       Archivierte GitHub-Repos anzeigen (Relaybox-Projekte markiert)
rb reaktivieren <Name|owner/repo>
                                Archiviertes Projekt wieder aktivieren (Sichtbarkeit bleibt, wie sie ist)

Optionen:
-p, --projekt <Name>            Projekt wählen, statt des Ordners, in dem du stehst
--mit <KI>                      KI für diesen Aufruf (vorschlagen, ausarbeiten, pruefen, design, bild, release,
                                doku; design und bild: codex|agy|claude-design)
--modell <Modell>               Modell nur für diesen Aufruf (start, claude|codex|agy|copilot, vorschlagen,
                                ausarbeiten, pruefen, design, bild, release, doku)
--entwickelt-mit <KI>           Nur rb pruefen: womit gebaut wurde, falls Relaybox es nicht weiß
--trotzdem                      Nur rb start und rb claude|codex|agy|copilot: auch starten, wenn jemand
                                anderes oder der Relaybox-Dienst gerade am Vorhaben baut (sonst fragt rb)
rb --version                    Fassung anzeigen
```

Außerhalb eines Projektordners wählt `-p <Projekt>` das Projekt, z. B. `rb -p wetterstation ideen`.

Projekte außerhalb des Projekte-Ordners holt `rb sync` auf einem neuen Rechner nicht von selbst: dort einmal selbst
klonen (oder mit `rb projekt add <Pfad>` neu aufnehmen). Vorhandene Ordner benutzt Relaybox wie gewohnt.
Rechnername und Projekte-Ordner lassen sich auch in der Mac-App ändern: **Einstellungen › Pool & Rechner › Dieser
Rechner**.

**Farben:** Das Cockpit nutzt seine vollen Farben nur, wenn das Terminal `COLORTERM=truecolor` (oder `24bit`) meldet,
sonst die 16 Grundfarben – das ist über SSH oft der Fall, weil `COLORTERM` dort meist nicht mitkommt. Mit
`NO_COLOR=1` oder `TERM=dumb` bleiben `rb` und das Cockpit ganz ohne Farbe; die gewählte Zeile trägt immer ein „›“.

### Welche KI, welches Modell?

Jede Rolle hat ihre KI: **Bauen**, **Planen & Ausarbeiten**, **Prüfen**, **Design & Bilder** und **Dokumentieren**
(ohne eigene Wahl dokumentiert die Bau-KI; Copilot dokumentiert nicht, solange Relaybox ihn nicht auf „nur lesen“
stellen kann). `rb antriebe` zeigt, was gilt.

**Welches Modell?** Je Rolle – Bauen, Planen, Prüfen, Design, Dokumentieren – legst du neben der KI auch das Modell
fest: `rb antriebe modell planen fable`, `rb antriebe modell bauen opus`, für ein einzelnes Projekt mit `-p`, für
einen einzelnen Aufruf mit `--modell`. Ohne Angabe läuft das Modell, das in der KI selbst eingestellt ist. Relaybox
gibt den Namen nur weiter; ob es das Modell gibt und was es kostet, entscheidet die KI und dein Vertrag dort.
Vorschläge für Namen zeigt `rb antriebe modelle` (im Cockpit `↑`/`↓` in der Modell-Eingabe, in der App der Knopf
„Vorschläge“) – das sind Hilfen, jeder andere Name geht auch.

**In einem Projekt anders?** Auch die KI einer Rolle kann in einem einzelnen Projekt eine andere sein:
`rb antriebe setzen bauen codex -p wetterstation` (zurück: `… wie-alle`), ansehen mit `rb antriebe -p wetterstation`.
Das Modell gehört immer zur KI – wechselt im Projekt die KI, gilt das Modell, das du für diese KI eingetragen hast.
Die Kreuz-Prüfung gilt je Projekt weiter: Stellst du dort „Bauen“ um, stellt Relaybox den Prüfer mit um und sagt es.
Für einen einzelnen Aufruf bleibt `--mit`. Diese Einstellungen gehören dir (sie liegen in deinem Pool), nicht dem
Team; Rechner mit einer älteren Relaybox-Fassung kennen sie nicht und starten dort die KI aller Projekte.

```text
rb antriebe -p wetterstation                        Was in wetterstation gilt (und was davon abweicht)
rb antriebe setzen bauen codex -p wetterstation     Dort baut Codex (der Prüfer wird mit umgestellt)
rb antriebe setzen pruefen agy -p wetterstation     … und Antigravity prüft
rb antriebe modell bauen gpt-x -p wetterstation     … Codex baut dort mit diesem Modell
rb antriebe modell bauen standard -p wetterstation  … dort mit dem Modell, das in Codex eingestellt ist
rb antriebe setzen bauen wie-alle -p wetterstation  Dort wieder die Bau-KI aller Projekte (ein mit umgestellter
                                                    Prüfer, der nichts mehr ändert, geht mit)
rb antriebe modell bauen gpt-x --ki codex           Modell für Codex vormerken (für rb codex …)
rb claude V-3 --modell haiku                        Nur diese Sitzung mit einem anderen Modell
```

In der Mac-App: **Einstellungen › KI & Terminal** (für alle Projekte) und Rechtsklick auf ein Projekt › **KI und
Modelle für dieses Projekt …**. Welche KI und welches Modell gearbeitet haben, steht am Vorhaben
(`… Sitzung gestartet (Modell: opus)`). Die Startangaben (`claude --model`, `codex -m`, `agy --model`,
`copilot --model`) sind für `claude` 2.1.349, `codex` 0.179.0 und `agy` 1.5.32 im echten Lauf belegt: Einmal-Antwort und
interaktiver Start nehmen das Modell an, ein unbekannter Modellname endet mit einem Fehler. Für Copilot stammen sie nur
aus der Hersteller-Doku.

### Rechte je Rolle

Wie das Modell lässt sich je Rolle einstellen, wie viel die KI in einer Sitzung im Terminal ohne Rückfrage darf – für
alle Projekte oder mit `-p` für eines (Mac-App: **Einstellungen › KI & Terminal**). Prüfen und Dokumentieren laufen
mit festen Rechten.

| Stufe | Claude Code | Codex | Antigravity |
|---|---|---|---|
| `standard` | nichts – wie in der KI eingestellt | nichts | nichts |
| `lesen` | `--permission-mode plan` | `-s read-only` | `--mode plan` |
| `aenderungen` | `--permission-mode acceptEdits` | `-s workspace-write` | `--mode accept-edits` |
| `voll` | `--permission-mode bypassPermissions` | `--dangerously-bypass-approvals-and-sandbox` | `--dangerously-skip-permissions` |

GitHub Copilot läuft immer wie eingestellt. `voll` führt alles ohne Rückfrage aus – nur für Projekte, denen du das
zutraust; `rb` sagt es vor jedem Start in Gelb.

### Sitzungen fortsetzen und Übergabe

Startet `rb` eine KI an einem Vorhaben, merkt es sich die Sitzung am Vorhaben (`… Sitzung gestartet (Sitzung: <ID>)`):
Claude Code bekommt die ID beim Start (`--session-id`), bei Codex und Antigravity liest `rb` sie danach aus deren
eigenen Dateien. Beim nächsten `rb start V-3` mit derselben KI fragt `rb`, ob es die letzte Sitzung fortsetzen soll
(`claude --resume`, `codex resume`, `agy --conversation`); `rb weiter V-3` tut es direkt, in der Mac-App „Letzte
Sitzung fortsetzen“ im Menü neben „Mit KI bearbeiten“. Das geht nur auf dem Rechner, auf dem die Sitzung lief.

Damit eine neue Sitzung, eine andere KI oder die Prüfung den Stand kennt, hält die Bau-KI am Ende eine kurze Übergabe
fest – der Bau-Auftrag bittet darum: `rb uebergabe V-3 "CSV fertig · PDF offen · nächster Schritt: Tests"`. Die
neueste Übergabe steht in `rb show`, im Inspektor der App, im nächsten Bau-Auftrag und im Auftrag der Prüf-KI (als
Angabe der Bau-KI, die sie am Code prüft).

### Verbrauch der Abos und Meldungen aufs Handy

`rb verbrauch` zeigt, was von den Abos noch übrig ist – so, wie es die KIs auf diesem Rechner selbst melden: Antigravity
über `agy usage`, Codex aus seinen Sitzungsdateien (der Stand am Ende der letzten Codex-Sitzung). Claude Code nennt
seinen Verbrauch nur in der Sitzung (`/usage`). Die Auswahl der KI in `rb start` zeigt den Codex-Stand daneben.

`rb meldungen an <Adresse>` schaltet Meldungen aufs Handy ein, wenn eine KI-Sitzung mindestens eine Minute gearbeitet
hat und auf dich wartet (oder eine Freigabe braucht). Die Adresse gilt nur auf diesem Rechner und bekommt einen kurzen
Text per HTTP POST im Stil von [ntfy](https://ntfy.sh) – z. B. ein eigenes ntfy-Thema mit schwer zu erratendem Namen
oder ein eigener ntfy-Server. Gesendet werden nur KI, Projekt und Vorhaben, nichts aus der Sitzung. Es geht mit Claude
Code (Hooks nur für diese Sitzung über `--settings`) und Codex (`notify`), noch nicht unter Windows.
`rb meldungen test` schickt eine Probe, `rb meldungen aus` schaltet sie ab.

### Prüf-KI: Tests ausführen

`rb pruefen` bittet die Prüf-KI, die vorhandenen Tests auszuführen. Ob sie dafür im Projektordner Befehle ausführen
darf, legt `rb antriebe setzen pruef-befehle an|aus` fest (Mac-App: **Einstellungen › Prüf-KI darf Befehle ausführen
(für Tests)**); Standard ist **an**. `rb pruefen` sagt unter der Kopfzeile, was gilt. Darf sie es nicht, schreibt die
Prüf-KI „Tests nicht ausgeführt“ in ihr Ergebnis.

| Prüf-KI | darf Befehle ausführen (`an`) | nur lesen (`aus`) |
|---|---|---|
| Claude Code (`claude`) | `claude -p <Auftrag> --allowedTools Bash` | `claude -p <Auftrag>` |
| Antigravity (Gemini, `agy`) | `agy --settings '{"permissions":{"allow":["command(*)"]}}' -p <Auftrag>` (ohne diese Regel lehnt `agy` Befehle ab, wenn seine eigenen Einstellungen sie nicht erlauben) | `agy --mode plan -p <Auftrag>` |
| ChatGPT (Codex, `codex`) | nicht belegt – es gilt die Einstellung der CLI | nicht belegt – es gilt die Einstellung der CLI |
| GitHub Copilot (`copilot`) | prüft nie (siehe Kreuz-Prüfung) | – |

### Doku je Vorhaben und Feature

**Doku je Vorhaben.** Nach bestandener Prüfung bietet `rb` an, die Doku schreiben zu lassen: Ziel, fachliche
Beschreibung, technische Umsetzung, betroffene Dateien, Prüfergebnisse und offene Punkte – als Datei im Projekt
(`docs/vorhaben/`), die mit „Stand sichern“ reist. Zu jedem Feature fasst Relaybox die Dokus seiner Vorhaben zusammen
(`docs/features/`). Wer dokumentiert, legst du wie bei den anderen Rollen fest (`rb antriebe setzen doku <KI>`,
`rb antriebe modell doku <Modell>`, beides mit `-p <Projekt>` auch nur für ein Projekt) – meist reicht ein kleineres
Modell. Die Doku-KI liest nur; die Datei schreibt Relaybox.

**Bei einem öffentlichen Repo ist die Doku öffentlich.** Sie wird Teil des Projekts; vor der ersten Doku eines Projekts
sagt `rb` das einmal. Relaybox schreibt in die Doku keine Namen von Personen oder Rechnern (nur KI, Modell und Datum),
und die Doku-KI ist gebeten, keine Zugangsdaten, Schlüssel und Namen zu nennen.

- **Wann?** `rb doku wann fragen` (Standard: nach bestandener Prüfung fragt `rb`), `immer` (ohne Rückfrage) oder `nie`
  (nur mit `rb doku <V-Nr>`) – das gilt nur für dich. `rb doku ordner <Ordner>` legt den Ordner fest; er gilt für alle,
  die am Projekt arbeiten. Weder `rb` noch die Mac-App schreiben eine Doku von selbst.
- **Was steht fest, was schreibt die KI?** Kopf, Prüfergebnisse (Prüfer-KI, Modell, Datum, Urteil), Abnahmekriterien
  und die Liste der betroffenen Dateien setzt Relaybox aus dem Verlauf und aus git zusammen; die KI schreibt Ziel,
  fachliche Beschreibung, technische Umsetzung und offene Punkte. Ändert die Doku-KI trotzdem etwas im Projekt, schreibt
  Relaybox keine Doku und sagt, welche Dateien betroffen sind.
- **Feature-Doku:** Die Übersicht eines Features (Stand, Vorhaben, Ziele, offene Punkte) setzt Relaybox ohne KI
  zusammen, sobald eine Vorhaben-Doku des Features geschrieben wird; den Überblick darüber schreibt die Doku-KI mit
  `rb doku F-3`. `rb doku auffrischen` bringt alle Feature-Dokus auf den Stand ihrer Vorhaben. Eine Doku, die du von
  Hand geändert hast, überschreibt Relaybox nur nach Rückfrage (oder mit `--neu`).
- **Ansehen:** `rb doku` zeigt, was dokumentiert ist, was fehlt und was veraltet ist (seit der Doku wurde
  weitergebaut); `rb show <V-Nr>` und das Cockpit (Taste `t`) nennen die Doku eines Vorhabens. In der Mac-App steht im
  Inspektor eines Vorhabens die Zeile **Doku** (Öffnen, Im Finder zeigen, Schreiben lassen – das läuft sichtbar im
  Terminal); Ordner und „Nach bestandener Prüfung“ stellst du per Rechtsklick auf ein Projekt › **Doku …** ein.
- **Copilot** dokumentiert nicht, solange Relaybox ihn nicht auf „nur lesen“ stellen kann.
- **Belegt im echten Lauf:** `claude` 2.1.349 (`--disallowedTools …`) und `codex` 0.179.0 (`exec -s read-only`) liefern
  die Doku im verlangten Format und ändern nichts – auch nicht, wenn das Vorhaben dazu auffordert oder die
  `.claude/settings.json` des Repos Schreiben erlaubt. **Antigravity** (`agy` 1.5.32, `--mode plan`) liefert keine Doku:
  Es bricht nach dem ersten Schritt ab. Nimm für die Doku `claude` oder `codex` (`rb antriebe setzen doku claude`).

### Claude Design – Voraussetzungen

**Design & Bilder:** UI-Entwürfe und Bilder laufen über GPT (Codex), Gemini (Antigravity) oder Claude Design (der
Befehl `/design` in Claude Code) – nie über eine gewöhnliche Claude-Code-Sitzung. Claude Design wählst du mit
`rb antriebe setzen design claude-design`, für einen Aufruf mit `--mit claude-design` oder in der Mac-App unter
**Einstellungen › KI & Terminal › Design & Bilder**. Dafür gilt:

- **Claude Code ab 2.1.265** – dort ist `/design` ein mitgelieferter Befehl (Skill). Aktualisieren: `claude update`.
- **Anmeldung mit einem claude.ai-Konto** (Pro, Max, Ultra, Team oder Enterprise) – nicht mit API-Schlüssel oder
  Gateway-Token. In Team- und Enterprise-Organisationen muss eine Inhaberin (Owner) die Vorlage „Claude Design“
  eingeschaltet haben.
- **Nicht verfügbar** mit kundenverwalteten Schlüsseln (CMEK), HIPAA oder Zero Data Retention und nicht über Amazon
  Bedrock, Google Vertex oder Microsoft Foundry.
- **Relaybox prüft vor dem Start** die Fassung von Claude Code und die Anmeldeart; passt eins nicht, startet nichts und
  `rb` sagt, was fehlt. Im Auftrag bittet Relaybox Claude außerdem, ohne `/design` nichts selbst zu entwerfen, sondern
  zu sagen, was fehlt.
- **Wo der Entwurf liegt:** als Seite bei claude.ai (privat, bis du ihn teilst) – nicht im Projektordner. `rb bild`
  legt mit Claude Design deshalb keine Bilddatei ab: den Entwurf im Browser als PNG exportieren oder Claude in der
  Sitzung bitten, ihn ins Projekt zu übernehmen.
- **Daten:** Projektinhalte gehen wie in jeder Claude-Sitzung an Anthropic.
- **Nur in deiner eigenen Sitzung:** `/design` braucht eine Sitzung, die du im Terminal führst – im Relaybox-Dienst
  (`rb-dienst`) ist Claude Design nicht verfügbar.
- **Belegt mit Claude Code 2.1.352** (claude.ai-Anmeldung): `claude "/design …"` nimmt den Befehl als Erstauftrag an,
  legt die Design-Seite an und fragt zuerst nach dem Design-System. Nicht belegt: was Claude Code ohne
  claude.ai-Anmeldung sagt und was geschieht, wenn die Vorlage „Claude Design“ in der Organisation abgeschaltet ist.

Rechner mit Relaybox 1.0.1 kennen Claude Design nicht und nehmen für Design dort Codex, bis sie aktualisiert sind. Die
Einstellung im Pool bleibt dabei erhalten.

### Backlog im Projektordner

Relaybox schreibt die offenen Vorhaben jedes Projekts nach `.relaybox/backlog.md`, damit jede KI-Sitzung sie sieht.
Die Datei gehört nicht ins Repo: Relaybox trägt sie in die Ausschlussliste von git ein (auch in weiteren
Arbeitskopien per `git worktree` und in Submodulen) und zählt sie nie als Änderung – `rb park` nimmt sie nicht mit,
`rb sync` lässt sich von ihr nicht aufhalten. Ist sie durch eine ältere Fassung doch ins Repo geraten, einmal
`git rm --cached .relaybox/backlog.md` ausführen und das committen.

### Pool umziehen

`rb pool umziehen <Zielpfad>` (Mac-App: **Einstellungen › Pool umziehen …**) kopiert den Pool, prüft jede Datei und
stellt erst dann diesen Rechner um. Im alten Ordner liegt danach `UMGEZOGEN.json`: Rechner, die noch mit ihm verbunden
sind, bekommen einen Hinweis (`rb status`, Cockpit, Mac-App) und ändern dort nichts mehr, bis sie mit
`rb pool setzen <neuer Ordner>` umgestellt sind.

### Projekte archivieren

`rb archivieren <Projekt>` (in der Mac-App: Rechtsklick auf das Projekt › **Archivieren …**) räumt ein fertiges
Projekt weg, ohne etwas zu verlieren. Voraussetzung ist die [GitHub CLI `gh`](https://cli.github.com), angemeldet
mit `gh auth login`.

1. **Erst prüfen:** Gibt es auf diesem Rechner ungesicherte Änderungen (auch in weiteren Arbeitskopien per
   `git worktree`), Zweige oder Änderungen, die nicht auf GitHub liegen (auch nicht per `rb park`), zeigt `origin`
   nicht auf das GitHub-Repo oder hat das Projekt keins, bricht Relaybox ab und sagt, was zu tun ist. Dann ist
   nichts geändert. Fehlt nur der gerade offene Zweig auf GitHub, bietet die Mac-App **Stand sichern und
   archivieren** an: erst sichern, dann wie gewohnt nachfragen.
2. **GitHub:** Ein öffentliches Repo wird zuerst privat geschaltet, dann archiviert (nur noch lesbar). Ein schon
   archiviertes öffentliches Repo bleibt öffentlich – archivierte Repos lassen sich nicht mehr umschalten.
3. **Relaybox:** Das Projekt verschwindet aus der Projektliste und seiner Kategorie; Backlog, Features und die KIs und
   Modelle, die du für das Projekt eingestellt hast, bleiben im Pool. Ein Archiv-Eintrag im Pool (`archive/`) merkt sich Kategorie und frühere Sichtbarkeit – für alle Rechner.
   Bei einem [gemeinsamen Backlog](#im-team-arbeiten-gemeinsames-backlog) bleibt das Backlog im Projekt-Repo (mit
   dem Repo nur noch lesbar); der Archiv-Eintrag merkt sich, dass es gemeinsam war. Warten noch Änderungen am
   gemeinsamen Backlog auf die Übertragung, bricht Relaybox vorher ab – erst `rb sync <Projekt>`, dann nochmal.
4. **Ordner:** Nur auf dem Rechner, der archiviert, kommt der Projektordner in den Papierkorb (macOS) bzw. in den
   freedesktop-Papierkorb (Linux, `~/.local/share/Trash`, auf anderen Laufwerken `.Trash-<uid>` im Wurzelordner
   des Laufwerks) bzw. in den Papierkorb des Laufwerks (Windows; auf einem Laufwerk ohne Papierkorb, etwa einem
   Netzlaufwerk, oder wenn der Ordner für den Papierkorb zu groß ist, bleibt er liegen). Gelöscht wird nie. Die Kopie eines gemeinsamen Backlogs auf diesem Rechner (siehe
   [Wo liegt was?](#wo-liegt-was)) kommt mit in den Papierkorb. Auf den anderen Rechnern räumt das nächste **Stand holen** über alle
   Projekte (`rb sync`, Mac-App: **Stand holen**) den Ordner genauso in den Papierkorb – mit derselben Prüfung wie
   in Schritt 1, vorher mit GitHub abgeglichen. Liegt dort noch etwas Ungesichertes, bleibt der Ordner mit Hinweis
   liegen (aufräumen dann mit `rb archivieren <Projekt>`, weiterarbeiten mit `rb reaktivieren <Projekt>`). Ebenso
   die Kopie eines gemeinsamen Backlogs – außer dort warten noch Änderungen daran; dann bleibt sie liegen, bis das
   Projekt wieder aktiv ist.

Geht unterwegs etwas schief (z. B. Papierkorb nicht erreichbar), sagt Relaybox genau, was schon erledigt ist; derselbe
Befehl macht dort weiter (Mac-App: **Fertig archivieren …** im Archiv). `rb archiv` (Mac-App: **Archiv** in der
Seitenleiste) zeigt alle archivierten Repos des GitHub-Kontos und seiner Organisationen, auch die außerhalb von
Relaybox archivierten. `rb reaktivieren` (**Wieder aktivieren**) hebt die Archivierung auf – Relaybox ändert dabei die
Sichtbarkeit nicht, ein privat geschaltetes Repo **bleibt privat** –, nimmt das Projekt wieder auf (mit Kategorie und
dem alten Backlog) und holt es auf diesen Rechner, falls der Ordner fehlt. Ein gemeinsames Backlog wird dabei wieder
verbunden und aus dem Projekt-Repo geholt.

### Updates

Die Mac-App fragt beim Start einmal bei GitHub (api.github.com) nach der neuesten Fassung – abschaltbar unter
**Einstellungen › Pool & Rechner › Updates**; dort sucht auch **Nach neuer Fassung suchen** von Hand und sagt das
Ergebnis. `rb` fragt nur auf `rb update` hin. Mit Homebrew installiert: `brew upgrade --cask relaybox`.

`rb install` bringt `rb` je System so in den Suchpfad:

| System | `rb install` |
|---|---|
| macOS | Verknüpfung `~/.local/bin/rb` auf das `rb` in der App – App-Updates bringen ein neues `rb` mit. |
| Linux | Kopie nach `~/.local/bin/rb` – ein späteres Aufräumen im Klon nimmt `rb` nicht weg. |
| Windows | Der Ordner der laufenden `rb.exe` kommt in den Suchpfad (PATH) deines Kontos; danach ein neues Terminal öffnen. |

## Im Team arbeiten: gemeinsames Backlog

Normalerweise liegt das Backlog eines Projekts in deinem Pool – nur du und deine Rechner sehen es. Arbeiten mehrere
Personen am selben Projekt, kann das Backlog stattdessen im Projekt-Repo liegen: auf einem eigenen Zweig
`relaybox/backlog`, getrennt vom Code. Es reist dann mit git zu allen, die das Repo haben – auch über einen
Firmen-Server hinter einem VPN. Jede Person behält ihren eigenen Pool.

**Einrichten – ein Befehl je Person:**

```bash
rb projekt backlog wetterstation gemeinsam
```

Die erste Person legt damit das gemeinsame Backlog an: Ihre Vorhaben, Features und Anhänge ziehen ins Repo, die
Nummern bleiben. Vorher sagt Relaybox, was passiert, und fragt nach. Ihre bisherigen Pool-Dateien bleiben als
Sicherung unter `projects/<Projekt>/privat-<JJJJ-MM-TT>/` im Pool liegen.

Alle anderen verbinden sich mit demselben Befehl. `rb projekt add` und `rb sync` weisen darauf hin, sobald ein Projekt
ein gemeinsames Backlog im Repo hat. Wer schon eigene Vorhaben hat, wird gefragt, ob sie dazukommen (mit neuer
Nummer, falls die alte schon vergeben ist) oder beiseitegelegt werden. In der Mac-App geht beides über einen
Rechtsklick auf das Projekt › **Backlog** › **Gemeinsam im Projekt-Repo …** oder über den Hinweis über dem Backlog.
Zurück in den eigenen Pool geht es mit `rb projekt backlog <Projekt> privat` – nur, solange keine Änderungen auf die
Übertragung warten.

**Was privat bleibt:** dein Eingang (Ideen ohne Projekt) und deine KI-Rollen (welche KI baut, plant, prüft …). Sie
liegen weiter in deinem Pool.

**Abgleich:** `rb` überträgt am Ende jedes Befehls, der etwas ändert; das Cockpit nach jeder Aktion, die Mac-App nach
jeder Änderung. **Stand holen** (`rb sync`, Taste `s`) holt, was die anderen geändert haben. Was andere auf dem Server
schon nummeriert haben, behält seine Nummer.

**Ohne VPN oder Netz:** Ist der Git-Server nicht erreichbar, bleibt jede Änderung auf diesem Rechner gespeichert und
trägt die Marke „wartet“ (die Nummer eines neuen Vorhabens kann sich dann noch ändern). Beim nächsten **Stand holen**
mit Verbindung wird übertragen. Relaybox wartet höchstens 20 Sekunden auf den Server.

**Wer baut gerade woran?** Startet jemand eine KI an einem Vorhaben, steht sein Name daran: „bei Anna“ in
`rb ideen`, im Cockpit und in der App. Wer selbst an so einem Vorhaben starten will, wird vorher gefragt.

**Sichtbarkeit:** Wer das Repo lesen darf, liest auch das Backlog – bei einem öffentlichen Repo also jeder. Wer
schreiben darf, kann es ändern. An deinen Notizen und neuen Vorhaben stehen dein Name aus git (`git config user.name`,
nie die E-Mail-Adresse) und der Name deines Rechners.

**Anhänge** im gemeinsamen Backlog dürfen höchstens 2 MB groß sein – sie liegen im Repo. Größere Dateien gehören ins
Projekt selbst. Zu große Anhänge bleiben beim Umstellen im Pool, das Vorhaben bekommt eine Notiz dazu.

**Erst alle eigenen Rechner aktualisieren, dann umstellen.** Eine ältere Relaybox kennt das gemeinsame Backlog nicht
und schreibt neue Vorhaben weiter in den Pool. Relaybox findet solche Vorhaben später und bietet an, sie zu übernehmen.

**Störungen:**

| Meldung (gekürzt) | Was tun |
|---|---|
| „Der Git-Server ist nicht erreichbar (VPN an?) … Änderungen warten“ | VPN oder Netz einschalten, dann **Stand holen**. Nichts geht verloren. |
| „Anmeldung beim Git-Server nötig“ | Einmal im Terminal `git ls-remote -- <Adresse>` ausführen und anmelden (Mac-App: **Im Terminal anmelden**). |
| „Der Server nimmt Änderungen am Zweig „relaybox/backlog“ nicht an“ | Die Verwaltung des Repos fragen (Checkliste unten). Deine Änderungen bleiben gespeichert. |
| „Das gemeinsame Backlog ist auf dem Server nicht mehr da“ | Deine Kopie ist vollständig: `rb projekt backlog <Projekt> gemeinsam --wiederherstellen`. |
| „Die Backlog-Kopie … gehört zu einem anderen Repo“ | `rb projekt backlog <Projekt> gemeinsam --neu-verbinden` (es wird vorher nichts gelesen oder geändert). |
| „… mit einer neueren Relaybox angelegt“ | Relaybox aktualisieren. |
| „… noch nicht geholt – erst „Stand holen““ | **Stand holen** (`rb sync <Projekt>`). |

**Checkliste für die Verwaltung des Repos:**

- Alle, die mitarbeiten, brauchen die Rechte, zu schreiben und Zweige anzulegen (bei Azure DevOps/TFS „Contribute“
  und „Create branch“).
- Keine Pull-Request-Pflicht auf `relaybox/*`: Relaybox lädt direkt auf den Zweig hoch. Sonst lehnt der Server ab
  (Azure DevOps/TFS: Fehler TF402455; GitHub: ein Regelsatz oder Branch-Schutz für diesen Zweig).
- Ältere TFS-Server mit „Limited Refs“: den Zweig `relaybox/backlog` für alle als Favorit markieren, sonst sehen ihn
  nicht alle.
- Klassische Pipelines mit dem Zweig-Filter `*` laufen sonst bei jeder Übertragung an – den Zweig ausnehmen. (Relaybox
  schreibt `[skip ci]` und `***NO_CI***` in jede Nachricht; GitHub Actions und Azure Pipelines überspringen den Lauf
  damit.)
- Automatiken, die alte Zweige aufräumen, müssen `relaybox/backlog` auslassen.

„Stand sichern“ und das gemeinsame Backlog sind mit einem Azure DevOps Server (TFS, im Firmennetz, Git über SSH) im echten Lauf belegt: Er nimmt eigene Verweise unter `refs/relaybox/…` an, auch für Commits, die auf keinem Branch liegen.

## Relaybox-Dienst (optional)

`rb` und die App bauen nie von selbst. Wer freigegebene Vorhaben ohne eigenes Zutun bauen lassen möchte, kann
zusätzlich den **Relaybox-Dienst** (`rb-dienst`) betreiben – ein getrenntes, freiwilliges Programm für einen Server
deiner Wahl (Linux, z. B. im Docker- oder LXC-Container). Er baut nur in Projekten, die es ausdrücklich erlauben, lässt
jedes Ergebnis von einer KI eines anderen Herstellers prüfen, lädt einen eigenen Zweig hoch und übernimmt nie selbst.
Aufträge gibt man mit `rb freigeben`, im Cockpit mit `b`, in der Mac-App oder vom Handy über seine kleine Web-Seite
(nur im eigenen VPN). Liegt das Backlog eines Projekts gemeinsam im Repo, kommt der Dienst auch ganz ohne Pool aus.
Einrichten, Sicherheit und Betrieb: [docs/dienst.md](docs/dienst.md).

## Tasten im Cockpit

`rb` ohne Befehl öffnet das Cockpit: links die Projekte, rechts das Backlog des gewählten Projekts. `?` zeigt dort
alle Tasten.

```text
↑/↓ oder j/k   Zeile wählen             Tab, ←/→     Spalte wechseln, Gruppe auf-/zuklappen
Bild↑/Bild↓    Seitenweise blättern     g/G          Anfang/Ende der Liste (auch Pos1/Ende)
Enter          KI starten (Auswahl)     o oder i     Details ansehen
n              Neu (Idee/Bug/Feature)   Leertaste    Markieren bzw. auf-/zuklappen
f              Als Fertig markieren     x            Löschen (fragt nach)
v              Ideen vorschlagen        a            Ausarbeiten
p              Prüfen (Zweit-KI)        d            Design / Bild
s              Stand holen (sync)       u            Stand sichern (park)
R              Neue Fassung             r            Anzeige neu laden
/              Filtern                  :            rb-Befehl eingeben (z. B. :archiv)
?              Alle Tasten              q            Beenden
b              Zum Bauen freigeben / Freigabe zurücknehmen (Relaybox-Dienst)
*              Ganze Gruppe markieren (nochmal: aufheben) – danach f oder x für alle markierten
Esc            Zurück: Filter leeren, Markierung aufheben, zur Projektspalte (beendet nie)
In den Details: e Bearbeiten · c Kriterium · g Bild aus der Zwischenablage · f Fertig · x Löschen
                Leertaste Abhaken · - Kriterium entfernen
In der KI-Auswahl: m Modell nur für diese Sitzung (dort ↑/↓: Vorschläge) · f als Bau-KI dieses Projekts merken
```

**Mehrere Vorhaben auf einmal:** Im Cockpit markiert die Leertaste ein Vorhaben und `*` die ganze Gruppe; danach gelten `f` (Fertig) und `x` (Löschen) für alle markierten. In der Mac-App hat jede Karte und jede Zeile ein Kästchen, das Kästchen im Kopf einer Spalte (in der Liste: eines Abschnitts) markiert alle, die sie gerade zeigt – mit gedrückter Umschalttaste markiert ein Klick alle bis zum zuletzt angeklickten. Oben erscheinen dann „Fertig“ und „Löschen“. Gelöschte Vorhaben lassen sich wiederherstellen.

In der Liste: `[freigegeben]` – für den Relaybox-Dienst zum Bauen freigegeben, `[Dienst baut]` – der Dienst baut gerade
daran, `[Dienst: Fehler]` – sein Lauf ist fehlgeschlagen. `b` gibt nur frei oder nimmt zurück; erlaubt das Projekt
mehrere Dienste, fragt das Cockpit, für welchen. Baut der Dienst gerade, fragt `Enter`, ob du trotzdem hier starten willst.

KI-Sitzungen starten in `rb` und der App nur auf Tastendruck – beide bauen nie von selbst. (Selbstständiges Bauen gibt es nur mit dem freiwilligen Relaybox-Dienst, siehe [docs/dienst.md](docs/dienst.md).)

## Wo liegt was?

**Auf jedem Rechner:**

- `~/.config/relaybox/config` – `POOL=` Sync-Ordner, `PROJECTS=` Ordner mit deinen Projekten (Standard `~/Developer`),
  `MACHINE=` Name dieses Rechners (Standard: Hostname; erlaubt sind Buchstaben, Ziffern, `-`, `_`, `.`). Zwei Rechner
  dürfen nicht denselben Namen tragen. Unter Linux liegt die Konfiguration unter `$XDG_CONFIG_HOME/relaybox`, wenn
  `XDG_CONFIG_HOME` gesetzt ist.
- `~/.config/relaybox/tui-state.json` – zuletzt gewähltes Projekt, zugeklappte Kategorien.
- **Unter Windows** liegt das alles unter `%LOCALAPPDATA%\Relaybox`: Konfiguration `%LOCALAPPDATA%\Relaybox\config`
  (und `tui-state.json` daneben), Zustand und Backlog-Kopien `%LOCALAPPDATA%\Relaybox\state`, Projekte standardmäßig
  unter `%USERPROFILE%\Developer`; `rb.exe` selbst liegt nach der Installation in `%LOCALAPPDATA%\Programs\Relaybox`.
- `~/.local/state/relaybox/` – Daten nur dieses Rechners, die weder in den Sync-Ordner noch ins Projekt gehören (unter
  Linux `$XDG_STATE_HOME/relaybox`).
- `~/.local/state/relaybox/backlogs/<Projekt>/` – Kopie des gemeinsamen Backlogs (nur bei Projekten mit gemeinsamem
  Backlog; enthält die Anmelde-Einstellungen des Projekts für git, deshalb nur für dich lesbar).
- `<Projekt>/.relaybox/backlog.md` – Spiegel des Backlogs für die KI, wird nicht eingecheckt.
- `<Projekt>/docs/vorhaben/` und `<Projekt>/docs/features/` – die Doku je Vorhaben und Feature (Ordner einstellbar mit
  `rb doku ordner`); gehört zum Projekt und reist mit „Stand sichern“ bzw. dem nächsten eigenen Commit.

**Auf dem Server des Relaybox-Dienstes** (nur, wenn du ihn betreibst – [docs/dienst.md](docs/dienst.md)):

- `~/.config/relaybox/dienst.conf` – Einstellungen des Dienstes (Name, Pool, Projekte, Tagesgrenze, Befehle fürs
  Ausliefern), Rechte 600; nie im Pool.
- `~/.config/relaybox/zugangscode` – Zugangscode der Web-Seite, Rechte 600.
- `DATEN/` (der in `dienst.conf` eingetragene Daten-Ordner) – Arbeitskopien, Protokolle und Lauf-Tagebuch.

Den Namen dieses Rechners ändert `rb rechner <Name>` oder die Mac-App unter **Einstellungen › Pool & Rechner**
(Abschnitt **Dieser Rechner**). Den Projekte-Ordner ändert `rb pool projekte <Ordner>`.

**Im Pool (für alle Rechner):** `projects.conf` (Projektliste), `organize.json` (Kategorien, KI-Rollen, wann `rb`
die Doku schreibt), `projects/<Name>/tasks`, `projects/<Name>/features` und `projects/<Name>/attachments`,
`projects/<Name>/doku.json` (Doku-Ordner des Projekts; bei gemeinsamem Backlog auf dessen Zweig), `inbox/` (mit
`inbox/attachments/`), `archive/`; mit dem Relaybox-Dienst zusätzlich `projects/<Name>/dienst.json` (ob und womit ein
Dienst im Projekt bauen darf), `projects/<Name>/dienst-laeufe/` (laufende Bauten) und `dienst/<Dienst>/status.json`
(Lebenszeichen des Dienstes). Diese Dateien schreibt nur Relaybox. Nach einem Pool-Umzug liegt im alten Ordner
`UMGEZOGEN.json`; die anderen Rechner bekommen dort einen Hinweis.

Den Ordner eines Projekts merkt sich `projects.conf` relativ zum Projekte-Ordner (immer mit `/`), als `~/…` oder als
absoluten Pfad des Rechners, der das Projekt aufgenommen hat. Ein absoluter Pfad eines Rechners mit anderem
Betriebssystem (etwa `C:\Projekte\…` auf einem Mac) wird nie geklont oder benutzt: `rb sync` meldet „… gehört zu
einem anderen Rechner“ – dann das Projekt hier mit `rb projekt add <Ordner>` neu zuordnen. Neue Projektnamen und
Anhänge müssen auf allen Systemen gültig sein (keines der Zeichen `< > : " | ? *`, kein Punkt oder Leerzeichen am
Ende, nicht `CON`, `NUL`, `COM1` …); vorhandene Projekte mit anderen Namen bleiben lesbar.

**Für Tests und Skripte** gehen `RELAYBOX_POOL` und `RELAYBOX_PROJECTS` vor der Konfigurationsdatei;
`RELAYBOX_CONFIG=/absoluter/Pfad/config` legt die Konfigurationsdatei selbst an einen anderen Ort – `rb` liest und
schreibt dann nur diese Datei. Ist die Variable gesetzt, aber kein absoluter Pfad (leer, relativ), bricht `rb` ab,
statt auf die echte Datei auszuweichen. Ebenso legt `RELAYBOX_STATE=/absoluter/Pfad` den Zustandsordner dieses
Rechners an einen anderen Ort; auch hier bricht `rb` bei einem leeren oder relativen Wert ab. `rb pool` zeigt, welcher
Zustandsordner gilt.

**Pool-Ordner immer lokal halten.** Viele Sync-Dienste laden Dateien erst bei Bedarf: kDrive („Lite Sync“), iCloud
Drive („Speicher optimieren“), OneDrive („Dateien bei Bedarf“), Dropbox („nur online“), Google Drive („Dateien
streamen“), Box, Nextcloud und ownCloud („virtuelle Dateien“) – und jedes verbundene Netzlaufwerk kann hängen.
Relaybox öffnet solche Platzhalter nicht – sonst bliebe `rb` stehen, bis der Dienst geladen hat –, wartet auf keine
Datei und keinen Ordner länger als fünf Sekunden (beim Speichern 15, bei Anhängen 60) und sagt stattdessen, wie viele
Dateien fehlen und bei welchem Dienst. Stell den Pool-Ordner einmal je Rechner so ein, dass er dort bleibt:

| Dienst | macOS | Windows |
|---|---|---|
| kDrive | Im Finder: Rechtsklick auf den Pool-Ordner › kDrive › „Immer lokal verfügbar machen“. | Im Explorer: Rechtsklick auf den Pool-Ordner › „Immer lokal verfügbar machen“. |
| iCloud Drive | Im Finder: Rechtsklick auf den Pool-Ordner › „Laden und behalten“. | Im Explorer: Rechtsklick auf den Pool-Ordner › „Immer auf diesem Gerät behalten“. |
| OneDrive | Im Finder: Rechtsklick auf den Pool-Ordner › „Immer auf diesem Gerät behalten“. | Im Explorer: Rechtsklick auf den Pool-Ordner › „Immer auf diesem Gerät behalten“. |
| Dropbox | Im Finder: Rechtsklick auf den Pool-Ordner › „Offline verfügbar machen“. | Im Explorer: Rechtsklick auf den Pool-Ordner › „Offline verfügbar machen“. |
| Google Drive | Im Finder: Rechtsklick auf den Pool-Ordner › „Offlinezugriff“ › „Offline verfügbar“. | Im Explorer: Rechtsklick auf den Pool-Ordner › „Offlinezugriff“ › „Offline verfügbar“ – oder in Google Drive „Dateien spiegeln“ einstellen. |
| Box | Im Finder: Rechtsklick auf den Pool-Ordner › „Offline verfügbar machen“. | Im Explorer: Rechtsklick auf den Pool-Ordner › „Offline verfügbar machen“. |
| Nextcloud | Im Finder: Rechtsklick auf den Pool-Ordner › „Immer lokal verfügbar machen“ – oder im Nextcloud-Programm die virtuellen Dateien für diesen Ordner abschalten. | Im Explorer: Rechtsklick auf den Pool-Ordner › „Immer lokal verfügbar machen“ – oder im Nextcloud-Programm die virtuellen Dateien für diesen Ordner abschalten. |
| ownCloud | Im Finder: Rechtsklick auf den Pool-Ordner › „Immer lokal verfügbar machen“ – oder im ownCloud-Programm die virtuellen Dateien für diesen Ordner abschalten. | Im Explorer: Rechtsklick auf den Pool-Ordner › „Immer lokal verfügbar machen“ – oder im ownCloud-Programm die virtuellen Dateien für diesen Ordner abschalten. |
| anderer Dienst mit Platzhaltern | Im Finder: Rechtsklick auf den Pool-Ordner und ihn dauerhaft auf diesen Mac laden (bei den meisten Diensten „Immer auf diesem Gerät behalten“ oder „Offline verfügbar machen“). | Im Explorer: Rechtsklick auf den Pool-Ordner › „Immer auf diesem Gerät behalten“. |

- **Nextcloud unter Linux:** Im Nextcloud-Programm die virtuellen Dateien für den Pool-Ordner abschalten – unter Linux lädt Nextcloud sie sonst nur auf Anforderung im eigenen Programm. (ownCloud genauso im ownCloud-Programm.)
- **Syncthing:** nichts zu tun – alle Dateien liegen immer vollständig auf dem Rechner.
- **Anderer Dienst oder Netzlaufwerk:** Stelle im Sync-Programm ein, dass der Pool-Ordner immer vollständig auf diesem Rechner liegt.

Erkennt Relaybox den Dienst nicht, hilft die Zeitgrenze: `rb` meldet „Der Pool antwortet nicht“ und ändert nichts.
Wartet `rb` länger als zwei Sekunden auf den Pool, sagt es das. Was gerade nur online liegt, zeigt `rb pool`
(Zeile „Verfügbarkeit“); `rb status` nennt es je Projekt. Für den Moment lässt `rb pool laden` die fehlenden Dateien
einmal laden (Nextcloud unter Linux geht nur über das Nextcloud-Programm) – dauerhaft hilft nur die Einstellung oben.

**Am echten Dienst geprüft** (18.12.2026, macOS 27, je ein Wegwerf-Ordner, der im Finder auf „nur online“ gestellt
war): **iCloud Drive**, **OneDrive** und **kDrive** (Lite Sync) – erkannt als der richtige Dienst, `rb status`, `rb pool`
und `rb neu` melden es in unter 0,1 s und laden nichts, die Mac-App zeigt den Hinweis, die Menü-Wortlaute im Finder
stimmen. `rb pool laden` lädt bei iCloud Drive und OneDrive. Dropbox, Google Drive, Box, Nextcloud und ownCloud: nicht
am echten Dienst geprüft – es gilt die Zeitgrenze; ihre Wortlaute sind aus den Texten der Hersteller übertragen. Heißt
der Eintrag bei dir etwas anders, ist der sinngemäß gleiche gemeint.

**Aktualisieren:** macOS – neue ZIP von den Releases; Linux – `git pull && ./scripts/install-linux.sh`; Windows – das
Installationsskript erneut ausführen. Ob es eine neuere Fassung gibt, zeigt `rb update`. **Entfernen:** App in den
Papierkorb, `~/.local/bin/rb` und `~/.config/relaybox` löschen; unter Windows `%LOCALAPPDATA%\Programs\Relaybox` und
`%LOCALAPPDATA%\Relaybox` löschen und den Eintrag im Suchpfad unter „Umgebungsvariablen für dieses Konto bearbeiten“
entfernen. Der Pool-Ordner bleibt.

## Aus dem Quellcode bauen

```bash
# CLI & Core-Tests (macOS, Linux & Windows)
swift test
swift build -c release --product rb

# Relaybox-Dienst (nur macOS & Linux)
swift build -c release --product rb-dienst

# Mac-App (macOS mit Xcode & XcodeGen)
cd App && xcodegen generate
xcodebuild -project Relaybox.xcodeproj -scheme Relaybox -configuration Release build
```

Unter Windows braucht es Swift 6.2 ([swift.org/install/windows](https://www.swift.org/install/windows/), mit den
C++-Werkzeugen von Visual Studio); `swift build -c release --product rb` legt `rb.exe` nach `.build\release`. Ein
Paket wie in den Releases (mit den Bibliotheken der Swift-Laufzeit) baut `scripts\paket-windows.ps1`, installiert wird
es mit `scripts\install-windows.ps1 -AusQuelle`.

Das Paket enthält neben `rb` das Programm `rbtestkind` – ein reines Hilfsprogramm für die Tests (`swift test` baut es
von selbst), das nie ausgeliefert wird; deshalb `--product rb` beim Bauen.

Wie man Relaybox für Tests von der eigenen Einrichtung trennt, steht unter [Wo liegt was?](#wo-liegt-was).

Eine Fassung veröffentlichen: [`docs/release.md`](docs/release.md).

## Lizenz

[MIT](LICENSE)
