# Relaybox-Dienst (`rb-dienst`) – optional

> **Stand:** Die Bau-Aufrufe von Claude Code, Codex und Antigravity sind im echten Lauf belegt (18.12.2026, im Container aus `packaging/dienst`; Tabelle unter [Anmelden](#anmelden)). Eine KI, die dort nicht als belegt steht, setzt der Dienst nur ein, wenn in `dienst.conf` `UNBELEGTE_KI="ja"` steht.

**Inhalt:** [Was ist der Dienst?](#was-ist-der-dienst) · [Sicherheit](#sicherheit) · [Einrichten](#einrichten) · [Anmelden](#anmelden) · [Web-Seite](#web-seite) · [Erlauben und freigeben](#erlauben-und-freigeben-rb-cockpit) · [Betrieb](#betrieb) · [Bekannte Grenzen](#bekannte-grenzen) · [Störungen](#störungen)

## Was ist der Dienst?

`rb` und die Mac-App starten KI-Sitzungen nur, wenn du sie auslöst, und immer im Vordergrund – sie bauen nie von selbst. Wer möchte, dass freigegebene Vorhaben ohne eigenes Zutun gebaut werden, kann zusätzlich den **Relaybox-Dienst** betreiben:

- ein **getrenntes, freiwilliges Programm** (`rb-dienst`), nicht Teil von `rb` und nicht der App;
- läuft auf einem Server deiner Wahl (zum Beispiel in einem Linux-Container);
- ist **nur ein weiterer Rechner am Pool** – die Rechner sprechen nicht miteinander, auch nicht mit dem Dienst;
- baut nur in Projekten, die es **ausdrücklich erlauben**, und nur Vorhaben, die jemand dafür freigegeben hat;
- lässt das Ergebnis von einer KI eines **anderen Herstellers** prüfen (die Kreuz-Prüfung gilt auch hier), lädt einen eigenen Zweig hoch und übernimmt nie selbst – „Fertig“ setzt ein Mensch.

`rb` und die App zeigen den Zustand des Dienstes an, mehr nicht.

## Sicherheit

Der Dienst baut selbstständig – das heißt: Er führt Code aus, den eine KI nach einem Text schreibt, den jemand anderes verfasst hat. Lies diesen Abschnitt, bevor du ihn einrichtest.

- **Wer Vorhaben schreiben darf, lässt Code auf dem Server laufen.** In einem erlaubten Projekt kann jeder, der ein Vorhaben anlegen und freigeben kann – beim gemeinsamen Backlog alle mit Schreibrecht aufs Repo –, die KI auf dem Server Befehle ausführen lassen. Erlaube den Dienst nur in Projekten, deren Vorhaben du vertraust.
- **Die KI läuft als Benutzer des Dienstes.** Sie kann alles lesen, was dieser Benutzer lesen kann: den Zugangscode der Web-Seite, `dienst.conf`, die Anmeldungen der KI-CLIs und das `gh`-Token. Dass sie nicht hochladen soll, ist nur eine Bitte im Auftrag – „pushe nicht“ verhindert nichts; das Token kann auch auf den Standardzweig hochladen. Eine bereinigte Umgebung (der Dienst gibt der KI keine `RELAYBOX_DIENST_*`-Variablen mit) hilft nicht gegen Dateizugriff.
- **Deshalb gehört zur Einrichtung:**
  - ein **eigener Container** (oder eigener Rechner) **ohne weitere Geheimnisse** – keine anderen Schlüssel, kein Docker-Socket, keine Freigaben auf andere Rechner;
  - ein **Token nur für die erlaubten Repos** und nur mit den nötigen Rechten (bei GitHub ein feingranulares Token: Inhalte lesen und schreiben, Vorschläge zum Übernehmen anlegen);
  - den **Standardzweig auf dem Git-Server schützen**: kein direktes Hochladen, Übernehmen nur über einen Vorschlag. Der Dienst lädt selbst nur `relaybox/dienst/…` hoch – erzwingen kann das aber nur der Server. `rb-dienst pruefen` erinnert daran, sehen kann der Dienst es nicht;
  - `dienst.conf` und `zugangscode` mit Rechten **600**, ihr Ordner **700**, der Daten-Ordner 700 – `rb-dienst einrichten` legt sie so an, `rb-dienst pruefen` meldet Abweichungen;
  - nach einem Verdacht den **Zugangscode neu erzeugen** (`rb-dienst zugangscode neu` – beendet alle Sitzungen der Web-Seite) und Anmeldungen und Tokens beim Hersteller widerrufen.
- **Ausliefern** steht nur in der lokalen Konfiguration des Servers (`PROJEKT.<Name>.AUSLIEFERN`), nie im Pool oder Repo; das Projekt kann es nur ein- und ausschalten. Der Befehl bekommt die Umgebung des Dienstes samt Umgebungsdatei (also auch dort stehende API-Schlüssel) – Einzelheiten unter [Betrieb](#betrieb).
- **Grenzen für Menge und Kosten:** Der Dienst beginnt höchstens `LAEUFE_PRO_TAG` Läufe je Kalendertag. Die Zahl ist frei wählbar – jede ganze Zahl ab 0, `0` heißt keine Grenze; fehlt die Zeile, gilt der Standard **10**. Einstellen lässt sie sich in `dienst.conf`, mit `rb-dienst laeufe <Zahl|keine|standard>` und auf der Web-Seite (Seite „Dienst“) – jeweils ohne Neustart, ab dem nächsten Vorhaben. Wer den Zugangscode hat, kann sie also ändern; über den Pool oder das Repo geht das nie. Ist die Grenze erreicht, bleibt ein freigegebenes Vorhaben freigegeben und bekommt die Notiz „Heute sind schon <n> Läufe gelaufen – weiter geht es morgen.“ Dazu begrenzt `KOSTEN_MAX_USD` optional die Kosten eines Laufs (nur bei `claude`, über dessen `--max-budget-usd`); diesen Wert gibt es nur in der Datei, weder als Befehl noch auf der Web-Seite.
- **Netz:** Die Web-Seite ist nur für das eigene VPN gedacht (siehe [Zugang nur per VPN](#zugang-nur-per-vpn) und [Web-Seite](#web-seite)). Nie per Tailscale Funnel oder einer anderen Freigabe ins offene Internet stellen.

**KI und Modell im Dienst.** Der Dienst baut, prüft und dokumentiert mit der KI und dem Modell, die für die Rolle gelten – in dieser Reihenfolge: was beim Projekt für den Dienst eingestellt ist (`dienst.json`), dann die KI-Rollen und Modelle des Projekts im Pool des Dienstes, dann die Einstellung für alle Projekte, sonst der Standard der KI. Copilot baut im Dienst nie, und geprüft wird immer von einer KI eines anderen Herstellers. Weil `dienst.json` bei einem gemeinsamen Backlog jeder mit Schreibrecht ändern kann, legt der Betreiber in der lokalen Konfiguration des Servers fest, welche Modelle der Dienst überhaupt einer KI mitgeben darf:

```
MODELLE_ERLAUBT="sonnet,opus"    # Komma-Liste genauer Namen; leer = jedes
```

Steht dort etwas und ist für einen Lauf ein anderes Modell eingestellt, beginnt der Lauf nicht – das Vorhaben bekommt die Notiz „Das Modell „…“ ist auf diesem Dienst nicht erlaubt.“ Ohne eingestelltes Modell läuft die KI mit ihrem eigenen Standard; das ist immer erlaubt.

## Einrichten

Der Dienst läuft unter Linux (oder macOS), nicht unter Windows. Er braucht `git`, für Vorschläge zum Übernehmen auf GitHub `gh`, und mindestens zwei KI-CLIs verschiedener Hersteller (eine baut, eine prüft).

**Erste Schritte** – gleich, wo der Dienst läuft:

1. `rb-dienst einrichten` – fragt Name, Pool-Ordner (leer: [ohne Pool](#betrieb-ohne-pool)), Daten-Ordner, Projekte, Name und E-Mail für die Commits und die Tagesgrenze; schreibt `dienst.conf` (Rechte 600) und erzeugt den Zugangscode der Web-Seite (wird einmal angezeigt).
2. `rb-dienst anmelden claude` (und `codex`, `agy`, `gh` – je nachdem, was installiert ist; siehe [Anmelden](#anmelden)).
3. `rb-dienst pruefen` – Selbsttest ohne KI-Auftrag: Rechte, Pool, git, KI-CLIs, Erlaubnis je Projekt, Zugriff aufs Repo.
4. `rb-dienst start` – läuft im Vordergrund; für den Dauerbetrieb über Docker oder systemd (unten).
5. In Relaybox das Projekt für den Dienst freischalten: `rb -p <Projekt> dienst erlauben <Dienst>` (oder in der Mac-App im Kontextmenü des Projekts). Danach Vorhaben mit `rb freigeben <V-Nr>` freigeben.

**git-Identität:** Ein frischer Server oder Container hat keine. Der Dienst committet deshalb mit `GIT_NAME` und `GIT_EMAIL` aus `dienst.conf` (Pflicht, `rb-dienst einrichten` fragt danach). Nimm als E-Mail die **noreply-Adresse** des Kontos beim Git-Server, keine private Adresse – sie steht in jedem Commit und damit im Repo.

### Einrichten mit Docker

Im Repo liegen ein Dockerfile und eine Compose-Datei (`packaging/dienst/`). Das Bild enthält `rb-dienst`, `rb`, `git` und `gh`, läuft als Benutzer `relaybox` (nicht root) und hat drei Datenbereiche: `/pool` (der Pool-Ordner), `/daten` (Arbeitskopien und Protokolle) und `/home/relaybox` (`dienst.conf`, Zugangscode, Anmeldungen der KI-CLIs). KI-CLIs kommen nur auf Wunsch ins Bild, nach den Installationswegen der Hersteller (Claude Code aus dessen Paketquelle, Codex als fertiges Programm aus den Releases von OpenAI, Antigravity mit dessen Installationsskript):

```bash
git clone https://github.com/WombatFirst220/relaybox.git && cd relaybox/packaging/dienst
# in compose.yml unter build › args die gewünschten KI-CLIs auf "1" setzen (MIT_CLAUDE, MIT_CODEX, MIT_AGY)
printf 'VPN_ADRESSE=<VPN-Adresse>\nPOOL_ORDNER=/pfad/zum/pool\n' > .env
install -m 600 /dev/null dienst.env          # API-Schlüssel, GH_TOKEN, Zugänge fürs Ausliefern
docker compose build
docker compose run --rm dienst einrichten    # Pool-Ordner: /pool, Daten-Ordner: /daten
docker compose run --rm dienst anmelden claude
docker compose run --rm dienst pruefen
docker compose up -d
```

Im Container fragt `rb-dienst einrichten` zusätzlich nach der Adresse der Web-Seite (Vorschlag aus `VPN_ADRESSE`: `http://<VPN-Adresse>:8787`) und trägt in `dienst.conf` (im Datenbereich `/home/relaybox/.config/relaybox/`) ein: `LAUSCHT="0.0.0.0:8787"`, `LAUSCHT_UEBERALL="ja"` und `ADRESSE="http://<VPN-Adresse>:8787"`. Im Container muss die Web-Seite auf allen Adressen lauschen; erreichbar ist sie trotzdem nur über die Adresse, die `compose.yml` veröffentlicht (`<VPN-Adresse>:8787`). `ADRESSE` muss genau die Adresse sein, die im Browser steht – sonst antwortet die Seite mit 421 (`rb-dienst pruefen` warnt, wenn sie fehlt). Ändern: `docker compose run --rm dienst einrichten` noch einmal (Enter übernimmt die übrigen Werte). Den Port nie ohne Adresse veröffentlichen (`8787:8787` hieße: auf allen Adressen des Servers). Die Compose-Datei gibt dem Container keinen Docker-Socket und keine zusätzlichen Rechte; ein kleiner Init-Prozess räumt beendete Kindprozesse ab, `docker stop` beendet den Dienst sauber (30 Sekunden Zeit).

Der Pool-Ordner auf dem Gastrechner muss für die Benutzer-Nummer des Containers (Standard 1000, beim Bauen änderbar: `RELAYBOX_UID`, `RELAYBOX_GID`) beschreibbar sein. Die KI-CLIs im Bild aktualisieren sich nicht selbst – neue Fassungen kommen mit `docker compose build --pull`.

### Einrichten im LXC-Container oder auf einem Server

In einem **unprivilegierten** LXC-Container (oder einer VM, einem kleinen Rechner) mit Ubuntu oder Debian:

```bash
sudo useradd --create-home relaybox
sudo -iu relaybox
# Swift 6 installieren: https://www.swift.org/install/linux/
git clone https://github.com/WombatFirst220/relaybox.git && cd relaybox
./scripts/install-linux.sh --dienst          # rb und rb-dienst nach ~/.local/bin
# KI-CLIs nach der Anleitung der Hersteller installieren (als relaybox), dann:
rb-dienst einrichten && rb-dienst anmelden claude && rb-dienst pruefen
```

Für den Dauerbetrieb liegt eine systemd-Einheit bei (`packaging/dienst/rb-dienst.service`: `User=relaybox`, Neustart nach einem Fehler, beim Beenden 30 Sekunden für den Dienst und alles, was er gestartet hat; API-Schlüssel in `/etc/relaybox/dienst.env`, Rechte 600). Die Anleitung steht oben in der Datei. Protokoll: `journalctl -u rb-dienst -f`.

### Zugang nur per VPN

Die Web-Seite gehört ins eigene VPN, nie ins offene Internet. Mit Tailscale:

- **`tailscale serve`** vor den lokalen Port: Der Dienst lauscht wie voreingestellt nur auf `127.0.0.1:8787`, und `tailscale serve --bg 8787` macht ihn im eigenen Tailnet unter `https://<Rechner>.<Tailnet>.ts.net` erreichbar (mit Zertifikat). Diese Adresse in `ADRESSE` eintragen. **Nicht** `tailscale funnel` – das stellt die Seite ins offene Internet.
- **Docker:** den Port nur auf der Tailscale-Adresse des Gastrechners veröffentlichen (`VPN_ADRESSE` in der Compose-Datei) – oder Tailscale im Gastrechner mit `tailscale serve` vor `127.0.0.1:8787` und den Port nur auf `127.0.0.1` veröffentlichen.

**Wer gilt als Absender?** Die Web-Seite nimmt Anfragen nur aus `ERLAUBTE_NETZE` an. Was sie als Absender sieht, hängt am Weg:

- Hinter **`tailscale serve`** kommt jede Anfrage von `127.0.0.1` – die Netz-Liste prüft dann nichts mehr; der Schutz sind Tailscale und der Zugangscode.
- Hinter **Docker** sieht der Dienst je nach Einrichtung die echte Adresse (Tailscale-Bereich, vorgegeben erlaubt) oder die Adresse der **Docker-Brücke** (`172.x`, bei Docker mit Benutzer-Proxy, rootless Docker, Docker Desktop). Dann bekommt jeder 403 – das Brücken-Netz in `ERLAUBTE_NETZE` eintragen (z. B. `172.16.0.0/12`) und den Port weiter nur auf der VPN-Adresse veröffentlichen.

Welche Adresse abgewiesen wurde, steht einmal im Protokoll des Dienstes („Abgewiesen: 172.18.0.1 ist nicht in ERLAUBTE_NETZE“; bei Docker `docker compose logs dienst`, bei systemd `journalctl -u rb-dienst`), die zuletzt abgewiesene zeigen `rb-dienst pruefen` und die Seite „Dienst“.

### Wie der Pool auf den Server kommt

Der Dienst ist ein weiterer Rechner am Pool: Er braucht den Pool-Ordner als gewöhnlichen, vollständig lokalen Ordner.

- **Syncthing** läuft ohne Bildschirm und hält alle Dateien immer vollständig vor – der einfachste Weg (auf dem Server oder im Gastrechner des Containers; den Ordner dann nach `/pool` einhängen).
- **Nextcloud/ownCloud:** mit dem Befehlszeilen-Programm (`nextcloudcmd` bzw. `owncloudcmd`) regelmäßig abgleichen, ohne virtuelle Dateien.
- **kDrive, iCloud Drive, OneDrive, Dropbox, Google Drive:** Ob und wie ein Abgleich ohne Bildschirm auf einem Linux-Server geht, ist für Relaybox nicht belegt – das wird nicht zugesagt. Platzhalter, die erst bei Bedarf geladen werden, erkennt der Dienst wie `rb` und öffnet sie nicht; damit kann er aber nicht bauen.
- **Ohne Pool:** Liegt das Backlog des Projekts gemeinsam im Repo, braucht der Dienst den Pool gar nicht – siehe [Betrieb ohne Pool](#betrieb-ohne-pool).

### Betrieb ohne Pool

Hat der Server keinen Zugang zum Pool (der Abgleichdienst hat keinen Client für Linux, oder der Dienst baut für ein Team), arbeitet er nur mit **gemeinsamen Backlogs im Repo**. Dafür bleibt `POOL` leer, und je Projekt steht die Adresse des Repos in `dienst.conf` – das Projekt muss in Relaybox ein gemeinsames Backlog haben (`rb projekt backlog <Projekt> gemeinsam`):

```
POOL=""
PROJEKTE="wetterstation"
PROJEKT.wetterstation.REPO="https://github.com/beispiel/wetterstation.git"
# nur wenn das Backlog nicht auf dem Standard-Zweig liegt:
PROJEKT.wetterstation.ZWEIG="relaybox/backlog"
```

`rb-dienst einrichten` fragt bei leerem Pool-Ordner je Projekt nach dieser Adresse.

- Der Dienst legt sich unter `DATEN/pool` einen eigenen, lokalen Ordner an (wird mit nichts abgeglichen), trägt dort die Projekte ein und holt ihre Backlogs aus dem Repo.
- **Abgleich alle 60 Sekunden.** Ein Vorhaben belegen heißt: Lauf-Datei schreiben, als Änderung auf den Backlog-Zweig hochladen. Wird das Hochladen abgewiesen, war jemand schneller – der Dienst zieht sich zurück.
- **Ohne Netz** belegt der Dienst nichts und schreibt nichts ans Vorhaben; im Protokoll steht einmal, dass der Git-Server nicht erreichbar ist, und wieder, sobald es klappt.
- Das **Lebenszeichen** bleibt lokal auf dem Server – es kommt nie auf den Backlog-Zweig (sonst wüchse dessen Verlauf alle fünf Minuten). Die Lauf-Datei wird nur beim Wechsel der Phase geschrieben. Darum erscheinen Dienste ohne Pool nicht unter `rb dienst`; ihren Zustand zeigen die Notizen am Vorhaben.
- Die **KI-Rollen** kommen nur aus `dienst.json` des Projekts (`rb dienst ki bauen|pruefen|doku <KI>`); Voreinstellungen aus einem Pool gibt es hier nicht – ohne `dokumentieren` dokumentiert die Bau-KI des Laufs.
- `rb-dienst pruefen` sieht nach, ob das Repo erreichbar ist und der Backlog-Zweig dort liegt.
- **Mit Docker** die Zeile mit `POOL_ORDNER` unter `volumes` in `compose.yml` weglassen; der Pool-Ordner wird dann nicht gebraucht.

## Anmelden

Die KI-CLIs und `gh` werden **einmal auf dem Server** angemeldet – von einem Mac wird nichts durchgereicht. `rb-dienst anmelden <claude|codex|agy|gh>` startet die eigene Anmeldung des Programms im Terminal (für einen Server ohne Browser jeweils der Weg mit Code zum Abtippen) und zeigt danach den Stand; ohne Angabe zeigt es den Stand aller Programme. Die Anmeldungen gehören den CLIs selbst – `rb-dienst` liest, kopiert und speichert sie nie.

| Programm | Anmeldung im Terminal | statt dessen mit Schlüssel | Stand |
|---|---|---|---|
| Claude Code | `claude auth login` | `ANTHROPIC_API_KEY` (oder ein Token aus `claude setup-token` als `CLAUDE_CODE_OAUTH_TOKEN`) | `claude auth status` |
| Codex | `codex login --device-auth` | Schlüssel einmal hinterlegen: `printenv OPENAI_API_KEY \| codex login --with-api-key` | `codex login status` |
| Antigravity | `agy login --no-browser` | `GEMINI_API_KEY` mit `"modelProvider": "gemini"` in den Einstellungen von `agy` | `agy login --status` |
| GitHub CLI | `gh auth login` | `GH_TOKEN` (feingranular, nur für die erlaubten Repos) | `gh auth status` |

**Abo oder API-Schlüssel?** Für einen Server empfehlen die Hersteller API-Schlüssel. Eine Abo-Anmeldung ist für die eigene, einzelne Nutzung gedacht. Bauen mehrere Personen über denselben Dienst, nimm API-Schlüssel. Nachzulesen bei den Herstellern:

- Anthropic: [Authentication](https://code.claude.com/docs/en/authentication) · [Legal and compliance › Authentication and credential use](https://code.claude.com/docs/en/legal-and-compliance)
- OpenAI: [Anmeldung](https://learn.chatgpt.com/docs/auth) · [Anmeldung in CI/CD](https://learn.chatgpt.com/docs/auth/ci-cd-auth) · [Ohne Rückfragen](https://learn.chatgpt.com/docs/non-interactive-mode.md)
- Google: [Installation und Anmeldung](https://antigravity.google/docs/cli/install) · [Ohne Bildschirm](https://antigravity.google/docs/cli/headless.md)
- GitHub: [gh auth login](https://cli.github.com/manual/gh_auth_login)

**Eine claude.ai-Anmeldung läuft ab.** Benutzen verlängert sie nicht; wann sie endet, zeigt `claude auth status --text` (Zeile „Sign-in ends“). Ein Token aus `claude setup-token` gilt ein Jahr. Vor jedem Lauf fragt der Dienst, ob die Bau-KI noch angemeldet ist; ist sie es nicht, baut er nicht und schreibt das ans Vorhaben.

**Belegt im echten Lauf:** Die Bau-Aufrufe ohne Rückfragen stammen aus `--help` und der Doku der Hersteller. Welche KI im echten Lauf geprüft ist, steht hier – bis dahin baut der Dienst nur mit `UNBELEGTE_KI="ja"`.

| KI | belegt mit Fassung | Ergebnis |
|---|---|---|
| Claude Code (`claude`) | 2.1.345 | baut ohne Rückfrage, nennt den Ordner; ein Hook und ein MCP-Server aus dem Repo laufen **nicht** (ohne die Schalter `--setting-sources user --strict-mcp-config` laufen beide – geprüft). `--max-budget-usd` endet mit Exit 1 und `"subtype": "error_max_budget_usd"`, prüft die Grenze aber erst nach einem Schritt: Bei 0,01 $ wurden 0,11 $ verbraucht. `--bare` geht mit einer claude.ai-Anmeldung nicht („Not logged in“) – nur mit API-Schlüssel. |
| Codex (`codex`) | 0.179.0 | baut ohne Rückfrage, nennt den Ordner – mit `-s danger-full-access`: Seine eigene Sandbox (bubblewrap) kann im Container ohne Sonderrechte keinen Namensraum anlegen, dann lehnt Codex jeden Befehl und jede Änderung ab. Das Abbild setzt deshalb `RELAYBOX_IM_CONTAINER=1`, und nur dann lässt der Dienst Codex ohne eigene Sandbox arbeiten – der Container ist die Grenze. Außerhalb des Containers bleibt es bei `-s workspace-write`. Das Abbild braucht das ganze Paket (`codex-package-…`), `codex` allein findet `codex-code-mode-host` nicht. |
| Antigravity (`agy`) | 1.6.0 | baut ohne Rückfrage, nennt den Ordner, auch in einem Ordner, den es nicht kennt – mit `--settings '{"permissions":{"allow":["command(*)"]}}'`: Ohne diese Regel lehnt der Druckmodus jeden Befehl ab (in jedem Modus) und verwirft dann die ganze Antwort (Exit 0, leere Antwort). |
| GitHub Copilot | – | baut im Dienst nie (Hersteller des Modells nicht erkennbar) |

Die Anmeldungen von Claude Code und Antigravity überstehen einen Neustart des Containers (Datenbereich `/home/relaybox`). Nicht belegt: welche Absender-Adresse die Web-Seite hinter Docker bzw. hinter `tailscale serve` sieht.

## Web-Seite

`rb-dienst start` öffnet zusätzlich eine kleine Web-Seite (ohne JavaScript, ohne fremde Dateien), über die man vom Handy aus Aufträge gibt. Sie ist nur für das eigene VPN (z. B. Tailscale) gedacht und so geschützt:

- **Lauschen:** nur auf diesem Rechner (`LAUSCHT="127.0.0.1:8787"`, Standard). Eine andere Adresse – z. B. `0.0.0.0` im Docker-Container – nimmt der Dienst nur mit `LAUSCHT_UEBERALL="ja"`; den Port dann nur auf der VPN-Adresse veröffentlichen.
- **Netze:** Anfragen kommen nur aus `ERLAUBTE_NETZE` an (Standard: dieser Rechner und die Tailscale-Bereiche `100.64.0.0/10`, `fd7a:115c:a1e0::/48`; eine leer gelassene Zeile `ERLAUBTE_NETZE=""` heißt: kein Netz), sonst Status 403 – gleich nach dem Verbinden, bevor die Anfrage gelesen wird. `X-Forwarded-For` wird nie ausgewertet. Jede abgewiesene Adresse steht einmal im Terminal des Dienstes („Abgewiesen: 172.18.0.1 ist nicht in ERLAUBTE_NETZE“), die letzte zeigt `rb-dienst pruefen` („Zuletzt abgewiesen: …“).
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

## Erlauben und freigeben (`rb`, Cockpit)

Ob ein Dienst in einem Projekt bauen darf und womit, steht beim Projekt in `dienst.json` – `rb` schreibt nur diese Datei und die Notizen am Vorhaben, es startet nie einen Bau:

```
rb dienst                                   Dienste im Pool: was sie bauen, ob sie sich melden, Läufe heute
rb -p wetterstation dienst erlauben bauserver
rb -p wetterstation dienst zeigen           erlaubte Dienste, Bau- und Prüf-KI samt Modell und Herkunft, Ergebnis
rb -p wetterstation dienst ki bauen codex   KI des Dienstes (standard: die KI aus rb antriebe für das Projekt)
rb dienst modell wetterstation bauen opus   Modell des Dienstes (standard: das Modell aus rb antriebe)
rb -p wetterstation dienst ki doku agy      KI, die nach bestandener Prüfung dokumentiert (Modell: rb dienst modell … doku …)
rb -p wetterstation dienst doku aus         keine Doku durch den Dienst (an: wieder einschalten, Standard)
rb -p wetterstation dienst ziel zweig       nur den Zweig hochladen (vorschlag: Vorschlag zum Übernehmen, Standard)
rb -p wetterstation dienst ausliefern an bauserver
rb freigeben V-12 [--dienst bauserver]      zum Bauen freigeben (--zurueck: zurücknehmen); die Stufe bleibt
rb dienst abbrechen V-12                    laufenden Bau abbrechen
```

Im Cockpit gibt `b` das gewählte Vorhaben frei oder nimmt die Freigabe zurück; die Liste zeigt `[freigegeben]`, `[Dienst baut]` und `[Dienst: Fehler]`. Baut der Dienst gerade an einem Vorhaben, fragen `rb start`, `rb <KI>` und `Enter` im Cockpit, ob man trotzdem selbst starten will. Prüfen muss im Dienst immer eine KI eines anderen Herstellers als die Bau-KI – `rb dienst ki pruefen` lehnt eine vom selben Hersteller ab. Auf dem Server muss das Projekt zusätzlich in `PROJEKTE` stehen. Die Tagesgrenze stellt nur der Server ein (`rb-dienst laeufe`, Web-Seite) – `rb` zeigt sie nur.

In der Mac-App steht dasselbe im Kontextmenü des Projekts unter „Relaybox-Dienst“ (je Dienst „Bauen auf „<Dienst>“ erlauben“ und „Nach bestandener Prüfung ausliefern“, dazu „Bauen mit“, „Prüfen mit“, „Nach bestandener Prüfung Doku schreiben“, „Dokumentieren mit“ und „Ergebnis“); die Karten zeigen „Zum Bauen freigegeben“, „Wird von „<Dienst>“ gebaut“ und „Fehler beim Bauen“, die Details eines Vorhabens „Zum Bauen freigeben“, „Freigabe zurücknehmen“ und „Bauen abbrechen“ (mit Rückfrage). Meldet sich ein erlaubter Dienst nicht mehr, steht das über dem Backlog des Projekts. Ohne Dienst im Pool zeigt die App nichts davon.

## Betrieb

`rb-dienst start` läuft im Vordergrund, bis er beendet wird. Alle 30 Sekunden sieht er nach, ob ein Vorhaben für ihn freigegeben ist, und baut immer nur eins zur selben Zeit; gemeinsame Backlogs holt er dafür alle 60 Sekunden vom Git-Server:

1. **Vorbereiten:** eigene Arbeitskopie je Projekt unter `DATEN/arbeit/<Projekt>`, neuer Zweig `relaybox/dienst/<V-Nr>` vom Standardzweig.
2. **Bauen** mit der Bau-KI, ohne Rückfragen; der Dienst prüft danach selbst, ob wirklich etwas geändert und lokal committet wurde.
3. **Prüfen** mit einer KI eines anderen Herstellers; gibt sie das Ergebnis zurück, bessert die Bau-KI nach (`NACHBESSERN`, Standard 1 Runde).
4. **Dokumentieren** (nur nach **bestandener** Prüfung, abschaltbar je Projekt mit `rb dienst doku aus` – Schalter `doku` in `dienst.json`, Standard an): Die Doku-KI liest nur und liefert Text, die Datei `docs/vorhaben/<V-Nr>-<kurztitel>.md` schreibt Relaybox – wie bei `rb doku`. Welche KI: `dienst.json › dokumentieren` (`rb dienst ki doku <KI|standard>`) → die Doku-KI des Projekts aus dem Pool des Dienstes (`rb antriebe setzen doku …`) → die Bau-KI dieses Laufs; Copilot dokumentiert nie. Das Modell wie bei den anderen Rollen (`rb dienst modell <Projekt> doku <Modell>`). Die persönliche Einstellung `rb doku wann` gilt im Dienst nicht – die Freigabe des Laufs ist die Zustimmung. Betroffene Dateien sind genau die Änderungen des Zweigs gegenüber seinem Ausgangspunkt. Ergebnis: ein eigener Commit `Doku zu <V-Nr>` nur mit der Doku-Datei und der aufgefrischten Feature-Doku, am Vorhaben `[doku:ok:<KI>] <Pfad>`. Verändert die Doku-KI etwas, setzt der Dienst seine Arbeitskopie auf den geprüften Stand zurück und schreibt `[doku:fehler:<KI>] …`. **Eine gescheiterte Doku hält den Lauf nicht auf:** Der Zweig wird ohne Doku hochgeladen, der Vorschlag zum Übernehmen nennt es („Doku fehlt: …“). Wie beim Bauen braucht der lesende Aufruf einer KI, der noch nicht im echten Lauf erprobt ist, `UNBELEGTE_KI="ja"`; `claude` bekommt auch hier keine Einstellungen, Hooks oder MCP-Server aus dem Repo (`--setting-sources user --strict-mcp-config`). Zeitgrenze `ZEIT_DOKU_MIN` (Standard 15), Protokoll `dokumentieren.log`. Bei einem öffentlichen Repo ist die Doku öffentlich.
5. **Hochladen:** nur der eigene Zweig `relaybox/dienst/…`, nie mit `--force`, nie der Standardzweig. Bei bestandener Prüfung, einem GitHub-Repo, `ziel: vorschlag` in `dienst.json` und angemeldetem `gh` legt der Dienst einen **Vorschlag zum Übernehmen** an (Titel `<V-Nr>: <Titel>`, darin Beschreibung, Abnahmekriterien und die Zusammenfassung der Prüfung). Sonst bleibt es beim Zweig – für TFS/Azure DevOps Server genügt das.
6. **Abschluss:** `[dienst:fertig:<Dienst>] Zweig … hochgeladen.` am Vorhaben, die Lauf-Datei im Pool verschwindet, die Arbeitskopie geht zurück auf den Standardzweig. Das Vorhaben bleibt in „Bauen“ – übernehmen und „Fertig“ setzen tut ein Mensch.
7. **Ausliefern** (freiwillig, Standard aus): nur wenn das Projekt es für diesen Dienst einschaltet (Schalter `ausliefern` in `dienst.json`), auf dem Server ein Befehl für das Projekt steht und die Prüfung **bestanden** ist. Der Befehl steht nur in der lokalen Konfiguration des Servers, nie im Pool oder Repo:

   ```
   PROJEKT.wetterstation.AUSLIEFERN="./deploy.sh staging"
   ```

   Er läuft mit `/bin/sh -c` in der Arbeitskopie auf dem geprüften Zweig – also vom **noch nicht übernommenen** Stand; gedacht für Test- oder Vorschau-Umgebungen. Zeitgrenze `ZEIT_AUSLIEFERN_MIN` (Standard 15), Protokoll `ausliefern.log`. Ergebnis am Vorhaben: `[dienst:ausgeliefert:<Dienst>] Ausgeliefert vom Zweig … (noch nicht übernommen).` oder `[dienst:ausliefern-fehler:<Dienst>] Der Befehl endete mit Code <n>.` – ein Fehlschlag macht den Bau nicht ungeschehen, der Zweig bleibt hochgeladen. Ist der Schalter an, aber auf dem Server kein Befehl hinterlegt, steht am Vorhaben `[dienst:fehler:<Dienst>] Ausliefern ist für <Projekt> eingeschaltet, aber auf „<Dienst>“ ist kein Befehl hinterlegt.` Ein Befehl, der in `dienst.json` steht, wird nie ausgeführt – dort gilt nur der Schalter. Ausgeliefert wird nie ohne bestandene Prüfung und nie von selbst ein zweites Mal; ein Abbruch am Vorhaben beendet ein begonnenes Ausliefern nicht – stand er schon vorher da, beginnt keins mehr („Das Ausliefern entfiel, weil der Abbruch angefordert wurde.“). Wird der Dienst während des Auslieferns beendet, endet auch der Befehl: „Das Ausliefern wurde unterbrochen und nicht wiederholt.“

   **Umgebung des Befehls:** die Umgebung des Dienstes samt seiner Umgebungsdatei (dort stehen die Zugänge fürs Ausliefern), ohne alle `RELAYBOX_DIENST_*`-Variablen, dazu `RELAYBOX_PROJEKT`, `RELAYBOX_VORHABEN` (z. B. `V-12`), `RELAYBOX_ZWEIG` und `RELAYBOX_COMMIT`. Der Befehl sieht damit auch die API-Schlüssel der KI-CLIs, wenn sie in derselben Umgebungsdatei stehen – gib im Befehl nur weiter, was das Ausliefern braucht. Was der Befehl in der Arbeitskopie anlegt (Build-Ordner und Ähnliches), sollte git ignorieren (`.gitignore`); sonst hält der nächste Lauf es für einen alten Zwischenstand und sichert es.

Kann der Dienst ein Ergebnis nicht in den Pool schreiben (der Pool ist umgezogen oder gerade nicht lesbar), merkt er es sich im Lauf-Tagebuch und trägt es beim nächsten Durchgang nach – mit der Zeit, zu der es geschah.

**Vor jedem Lauf** fragt der Dienst, ob die Bau-KI noch angemeldet ist. Ist sie es nicht, baut er nicht und schreibt an das Vorhaben `[dienst:fehler:<Dienst>] <KI> ist auf „<Dienst>“ nicht mehr angemeldet.` – nach `rb-dienst anmelden <KI>` gibt man es neu frei. Ist der Pool-Ordner gerade nicht erreichbar (oder umgezogen), beginnt kein neuer Lauf; das steht einmal im Protokoll des Terminals und als letzter Fehler im Lebenszeichen.

**Zeitgrenzen:** Bauen höchstens `ZEIT_BAUEN_MIN` Minuten (Standard 60), Prüfen höchstens `ZEIT_PRUEFEN_MIN` (Standard 20), Dokumentieren höchstens `ZEIT_DOKU_MIN` (Standard 15 – danach geht der Lauf ohne Doku weiter), Ausliefern höchstens `ZEIT_AUSLIEFERN_MIN` (Standard 15). Wird es länger, beendet der Dienst die KI, sichert den Zwischenstand und schreibt z. B. `[dienst:fehler:<Dienst>] Das Bauen hat länger als 60 Minuten gedauert und wurde beendet. Der Zwischenstand ist gesichert.`

**Abbrechen:** Während eines Laufs liest der Dienst das Vorhaben alle 30 Sekunden. Steht dort ein Abbruch (`[dienst:stopp:<Dienst>]` – aus `rb`, der App oder der Web-Seite), beendet er die KI samt allem, was sie gestartet hat, sichert den Zwischenstand und schreibt `[dienst:abgebrochen:<Dienst>] Bauen abgebrochen. Der Zwischenstand ist gesichert (…).` – in der Klammer steht, wo er liegt: auf dem Server unter `refs/relaybox/<Dienst>/…`, oder – wenn der Server keine eigenen Refs annimmt oder nicht erreichbar ist – nur auf dem Rechner des Dienstes im lokalen Zweig `relaybox/dienst/rettung-<Zeit>`. Hochgeladen wird dann nichts.

**Beenden und Neustart:** `SIGTERM` (Dienst-Verwaltung, `docker stop`) oder Strg-C beenden den Dienst sauber: eine laufende KI wird beendet, der Zwischenstand gesichert, die Lauf-Datei bleibt mit „wartet“ und einem Versuch mehr stehen; der Dienst endet mit 0. Beim nächsten Start nimmt er solche Läufe zuerst auf – auch nach einem Absturz:

- stand der Lauf in „vorbereiten“, „bauen“ oder „prüfen“, wird der Zwischenstand gesichert und der Lauf **einmal** von vorn begonnen; wird auch dieser zweite Versuch unterbrochen, endet er mit `[dienst:fehler:<Dienst>] Der Bau wurde zweimal unterbrochen. Der Zwischenstand ist gesichert.` und wird ohne neue Freigabe nicht wiederholt;
- „dokumentieren“ beginnt noch einmal vom geprüften Stand (was der unterbrochene Doku-Lauf hinterließ, fällt weg), danach wird hochgeladen;
- „hochladen“ wird wiederholt (der Zweig ist schon committet);
- „ausliefern“ wird **nie** von selbst wiederholt: `[dienst:ausliefern-fehler:<Dienst>] Das Ausliefern wurde unterbrochen und nicht wiederholt.`

**Protokolle** bleiben auf dem Server, nie im Pool: `DATEN/protokolle/<Projekt>/<Lauf>/` mit `lauf.json` (Tagebuch des Laufs), `bauen.log`, `pruefen.log` und `dokumentieren.log` (bei Nachbesserungen `bauen-2.log` …). Was davon in Notizen, im Vorschlag zum Übernehmen oder im Tagebuch landet, wird vorher **geschwärzt**: bekannte Schlüsselmuster (`sk-…`, `sk-ant-…`, `ghp_…` und die anderen GitHub-Token, `github_pat_…`, `AIza…`), die Werte von Umgebungsvariablen des Dienstes, deren Name ein Geheimnis nennt (`…KEY`, `…TOKEN`, `…SECRET`, `…PASSWORD` – also auch die aus der Umgebungsdatei des Dienstes), und der Zugangscode; Steuerzeichen fallen weg. Die ganzen Protokolle selbst werden nicht geschwärzt – sie liegen nur im Daten-Ordner (Rechte 0700). Protokolle älter als 30 Tage räumt der Dienst weg, ebenso die ältesten, sobald alle zusammen mehr als 500 MB belegen.

## Bekannte Grenzen

- **Doppelt bauen im seltenen Fall:** Belegt der Dienst ein Vorhaben, wartet er die Setzzeit ab (`SETZZEIT_SEK`, Standard 30 Sekunden) und sieht nach, ob jemand anderes schneller war. Braucht der Abgleich des Pools länger als diese Zeit, kann es passieren, dass ein Mensch und der Dienst (oder zwei Dienste) dasselbe Vorhaben bauen. Das kostet Geld, zerstört aber nichts – jeder arbeitet auf seinem eigenen Zweig.
- **Unbelegte KI-Aufrufe:** siehe [Anmelden](#anmelden) – bis zum Beleg im echten Lauf baut der Dienst nur mit `UNBELEGTE_KI="ja"`.
- **Claude Design** gibt es im Dienst nicht (braucht eine Sitzung im Terminal); **GitHub Copilot** baut im Dienst nie.
- **Ohne Pool** sieht niemand das Lebenszeichen des Dienstes; `rb dienst` listet ihn nicht ([Betrieb ohne Pool](#betrieb-ohne-pool)).
- **Kein Windows:** `rb-dienst` wird unter Windows nicht gebaut.

## Störungen

Zuerst `rb-dienst pruefen` – es sagt zu jedem Punkt in einem Satz, was fehlt, und wie man es behebt.

| Was du siehst | Was los ist | Was hilft |
|---|---|---|
| „Noch keine Einrichtung gefunden“ | `dienst.conf` fehlt (oder `RELAYBOX_DIENST_CONFIG` zeigt woanders hin). | `rb-dienst einrichten` |
| „… ist für andere lesbar (Rechte 644, erwartet 600)“ | Rechte von `dienst.conf`, `zugangscode` oder ihrem Ordner zu offen. | den angezeigten `chmod`-Befehl ausführen |
| „Pool-Ordner nicht gefunden“ / „nicht lesbar“ | Der Sync-Ordner ist auf dem Server nicht (mehr) da oder nicht eingehängt. | Sync-Programm prüfen; bei Docker den Datenbereich `/pool` |
| „<KI> ist nicht angemeldet“ / Notiz „… ist auf „<Dienst>“ nicht mehr angemeldet“ | Anmeldung fehlt oder ist abgelaufen. | `rb-dienst anmelden <KI>`, danach das Vorhaben neu freigeben |
| „Der Server nimmt Zweige des Dienstes nicht an“ | Das Token darf nicht hochladen, oder der Server sperrt `relaybox/dienst/…`. | Rechte des Tokens bzw. die Regeln am Git-Server |
| Web-Seite antwortet mit 403 | Absender nicht in `ERLAUBTE_NETZE` (oft die Docker-Brücke). | abgewiesene Adresse im Protokoll bzw. in `rb-dienst pruefen` nachsehen, Netz eintragen ([Zugang nur per VPN](#zugang-nur-per-vpn)) |
| Web-Seite antwortet mit 421 | Aufgerufen unter einer Adresse, die nicht `ADRESSE` ist. | `ADRESSE` auf die Adresse setzen, unter der die Seite aufgerufen wird |
| „Die Web-Seite startet nicht“ | Port belegt oder Lausch-Adresse nicht erlaubt (`0.0.0.0` ohne `LAUSCHT_UEBERALL="ja"`). | `LAUSCHT` ändern bzw. `LAUSCHT_UEBERALL="ja"` (nur im Container) |
| Vorhaben bleibt freigegeben, Notiz „Heute sind schon <n> Läufe gelaufen …“ | Die Tagesgrenze ist erreicht. | morgen geht es weiter – oder `rb-dienst laeufe <Zahl>` |
| Vorhaben wird nicht gebaut, keine Notiz | Projekt nicht in `PROJEKTE`, im Projekt nicht erlaubt, oder der Dienst läuft nicht. | `rb-dienst pruefen`, `rb dienst` (zeigt das Lebenszeichen) |
