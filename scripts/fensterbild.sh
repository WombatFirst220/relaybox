#!/bin/bash
# Fensterbild der Mac-App: baut den Debug-Build dieser Arbeitskopie, startet ihn auf einem Test-Pool mit erfundenen
# Projekten, nimmt NUR sein Fenster auf und beendet ihn wieder.
#
# Nutzung: scripts/fensterbild.sh <bild.png> [--pool <Ordner>] [--neu] [--warten <Sek>] [--fenster <Titel>]
#                                 [--gh-attrappe ok|nicht-angemeldet|netzfehler] [--projekte-aus-datei] [--ohne-pool]
#   --pool         Test-Pool (Standard: ${TMPDIR:-/tmp}/relaybox-fensterbild/pool). Daneben liegen
#                  <Pool>-projekte, <Pool>-remotes, <Pool>-config und <Pool>-arbeit (Protokolle).
#   --neu          Test-Pool samt Beispielprojekten neu anlegen (sonst nur, wenn er fehlt)
#   --warten       Sekunden zwischen erstem Fenster und Aufnahme (Standard 4)
#   --fenster      das Fenster, dessen Titel dies enthält; sonst das größte der App. „Einstellungen“ meint das
#                  Einstellungsfenster (sein Titel ist der Name des gewählten Reiters).
#   --gh-attrappe  Archiv-Einträge im Test-Pool anlegen und die gh-Attrappe in diesem Modus antworten lassen
#   --projekte-aus-datei  die App ohne RELAYBOX_PROJECTS starten: Es gilt PROJECTS= der Test-Konfiguration, und der
#                  Projekte-Ordner lässt sich in den Einstellungen ändern (schreibt nur <Pool>-config)
#   --ohne-pool    die App wie beim ersten Start: leere Konfiguration (<Pool>-config-leer, vor jedem Start geleert),
#                  ohne RELAYBOX_POOL/RELAYBOX_PROJECTS – der Willkommensbildschirm
#
# Zustände ohne Klick: RELAYBOX_DEBUG_* aus der Umgebung werden an die App durchgereicht (nur Debug-Build, siehe
# App/Mac/DebugStart.swift), z. B. RELAYBOX_DEBUG_AUSWAHL=archiv scripts/fensterbild.sh archiv.png --gh-attrappe ok
#
# Sicher: Nichts startet im Terminal (RELAYBOX_DEBUG_TERMINAL=protokoll: die App meldet den Befehl nur). Die echte
# Konfiguration (~/.config/relaybox), der echte Pool und die Einstellungen einer installierten Relaybox bleiben
# unberührt (RELAYBOX_CONFIG/RELAYBOX_STATE/RELAYBOX_POOL/RELAYBOX_PROJECTS zeigen auf den Test-Pool, der
# Debug-Build hat eine eigene Bundle-ID). GitHub wird nie gefragt: „https://github.com/…“ führt per git-insteadOf auf
# lokale Bare-Repos, statt gh antwortet immer die Attrappe aus scripts/pruef-attrappen/ (Standard-Modus ok), und die
# Update-Suche beantwortet RELAYBOX_DEBUG_UPDATE (Standard aktuell).
# Das Terminal braucht die Freigabe „Bildschirmaufnahme“.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)

usage() {
  sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'
  exit "${1:-2}"
}

[ $# -ge 1 ] || usage
case "$1" in -h|--help) usage 0 ;; -*) echo "Erst den Namen des Bildes angeben." >&2; usage ;; esac
OUT=$1
shift
BASE="${TMPDIR:-/tmp}"
POOL="${BASE%/}/relaybox-fensterbild/pool"
FRESH=0
WAIT=4
TITLE=""
GHMODE=""
PROJECTS_FROM_FILE=0
NO_POOL=0
while [ $# -gt 0 ]; do
  case "$1" in
    --pool) POOL=${2:?--pool braucht einen Ordner}; shift 2 ;;
    --neu) FRESH=1; shift ;;
    --warten) WAIT=${2:?--warten braucht Sekunden}; shift 2 ;;
    --fenster) TITLE=${2:?--fenster braucht einen Titel}; shift 2 ;;
    --gh-attrappe)
      GHMODE=${2:?--gh-attrappe braucht ok, nicht-angemeldet oder netzfehler}
      case "$GHMODE" in ok|nicht-angemeldet|netzfehler) ;; *) echo "--gh-attrappe: ok, nicht-angemeldet oder netzfehler" >&2; exit 2 ;; esac
      shift 2 ;;
    --projekte-aus-datei) PROJECTS_FROM_FILE=1; shift ;;
    --ohne-pool) NO_POOL=1; shift ;;
    -h|--help) usage 0 ;;
    *) echo "Unbekannt: $1" >&2; usage ;;
  esac
done

case "$OUT" in /*) ;; *) OUT="$PWD/$OUT" ;; esac
case "$POOL" in /*) ;; *) POOL="$PWD/$POOL" ;; esac
POOL=${POOL%/}
PROJ="$POOL-projekte"
REMOTES="$POOL-remotes"
CONFIG="$POOL-config"
WORK="$POOL-arbeit"
DD="$ROOT/.build/fensterbild-dd"
mkdir -p "$(dirname "$OUT")" "$WORK"

command -v xcodegen >/dev/null || { echo "xcodegen fehlt (brew install xcodegen)." >&2; exit 1; }

# 1. Bauen: rb (für den Test-Pool) und die App als Debug-Build
echo "Baue rb und die App (Debug) …"
(cd "$ROOT" && swift build --product rb -q) > "$WORK/build-rb.log" 2>&1 \
  || { grep -E "error:" "$WORK/build-rb.log" | head -20 >&2; echo "rb ließ sich nicht bauen – Protokoll: $WORK/build-rb.log" >&2; exit 1; }
RB="$ROOT/.build/debug/rb"
(cd "$ROOT/App" && xcodegen generate --quiet && xcodebuild -project Relaybox.xcodeproj -scheme Relaybox -configuration Debug \
    -derivedDataPath "$DD" CODE_SIGNING_ALLOWED=NO build) > "$WORK/build-app.log" 2>&1 \
  || { grep -E "error:" "$WORK/build-app.log" | head -20 >&2; echo "Die App ließ sich nicht bauen – Protokoll: $WORK/build-app.log" >&2; exit 1; }
APP="$DD/Build/Products/Debug/Relaybox.app/Contents/MacOS/Relaybox"
[ -x "$APP" ] || { echo "App fehlt nach dem Bauen: $APP" >&2; exit 1; }
FID="$WORK/fenster-id"
if [ ! -x "$FID" ] || [ "$ROOT/scripts/fenster-id.swift" -nt "$FID" ]; then
  swiftc -O "$ROOT/scripts/fenster-id.swift" -o "$FID" > "$WORK/build-fenster-id.log" 2>&1 \
    || { echo "fenster-id ließ sich nicht bauen – Protokoll: $WORK/build-fenster-id.log" >&2; exit 1; }
fi

# 2. Umgebung: nur Test-Pool, eigene git-Konfiguration, GitHub auf lokale Bare-Repos, gh-Attrappe vorn im PATH
export RELAYBOX_POOL="$POOL" RELAYBOX_PROJECTS="$PROJ" RELAYBOX_CONFIG="$CONFIG" RELAYBOX_STATE="$WORK/zustand" NO_COLOR=1
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$WORK/gitconfig"
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0="url.$REMOTES/.insteadOf" GIT_CONFIG_VALUE_0="https://github.com/"
export PATH="$ROOT/scripts/pruef-attrappen:$PATH" GH_ATTRAPPE="${GHMODE:-ok}" GH_ATTRAPPE_LOG="$WORK/gh-attrappe.log"
# Knöpfe, die das Terminal öffnen (KI starten, Bild erzeugen, Im Terminal anmelden …), starten dort nichts: Die App
# schreibt den Befehl nur ins Protokoll (im echten Terminal liefe er sonst gegen den echten Pool).
export RELAYBOX_DEBUG_TERMINAL="${RELAYBOX_DEBUG_TERMINAL:-protokoll}"
# „Nach neuer Fassung suchen“ fragt nicht GitHub: die Antwort kommt aus RELAYBOX_DEBUG_UPDATE (Standard: aktuell)
export RELAYBOX_DEBUG_UPDATE="${RELAYBOX_DEBUG_UPDATE:-aktuell}"
printf '[user]\n\tname = Beispiel\n\temail = beispiel@example.invalid\n[init]\n\tdefaultBranch = main\n' > "$GIT_CONFIG_GLOBAL"

# ein Git-Projekt mit „origin“ auf github.com/beispiel/<Name> (in Wahrheit ein lokales Bare-Repo)
make_repo() {
  local name=$1
  git init -q --bare "$REMOTES/beispiel/$name.git"
  git init -q "$PROJ/$name"
  (cd "$PROJ/$name" && printf '# %s\n' "$name" > README.md && git add README.md && git commit -qm "Erster Stand" \
    && git remote add origin "https://github.com/beispiel/$name.git" && git push -q -u origin main)
}

# 3. Test-Pool mit erfundenen Projekten
if [ "$FRESH" = 1 ]; then rm -rf "$POOL" "$PROJ" "$REMOTES" "$CONFIG"; fi
if [ ! -d "$POOL" ]; then
  echo "Lege den Test-Pool an: $POOL"
  rm -rf "$PROJ" "$REMOTES" "$CONFIG"
  mkdir -p "$POOL" "$PROJ" "$REMOTES/beispiel"
  printf 'POOL="%s"\nPROJECTS="%s"\nMACHINE="werkstatt-mac"\n' "$POOL" "$PROJ" > "$CONFIG"
  for p in wetterstation rezeptbuch vereinsseite; do
    make_repo "$p"
    "$RB" projekt add "$PROJ/$p" >/dev/null
  done
  (cd "$PROJ/wetterstation" \
    && "$RB" neu "Regenmenge pro Stunde anzeigen" -d "Im Tagesverlauf soll man sehen, wann es wie stark geregnet hat." >/dev/null \
    && "$RB" bug "Luftdruck zeigt nach dem Aufwachen null" >/dev/null \
    && "$RB" neu "Diagramme im dunklen Modus lesbar machen" >/dev/null \
    && "$RB" neu "Warnung bei Frost aufs Handy" >/dev/null \
    && "$RB" fertig V-4 >/dev/null)
  (cd "$PROJ/rezeptbuch" && "$RB" neu "Einkaufsliste aus Rezepten" >/dev/null && "$RB" neu "Portionen umrechnen" >/dev/null)
  (cd "$WORK" && "$RB" neu "Idee unterwegs: Fotos sichern" >/dev/null)   # außerhalb eines Projekts: landet im Eingang
fi

# 4. Archiv-Einträge (nur mit --gh-attrappe): „war öffentlich“, noch in der Projektliste, langer Name mit Ordner
LONG=messdaten-auswertung-fuer-die-jahresberichte-der-wetterstationen-im-alpenvorland
archive_record() {   # <Name> <vorher sichtbar> <archiviert am> <Rechner>
  mkdir -p "$POOL/archive"
  [ -f "$POOL/archive/$1.json" ] && return 0
  printf '{\n  "archivedAt" : "%s",\n  "machine" : "%s",\n  "name" : "%s",\n  "previousVisibility" : "%s",\n  "remote" : "https://github.com/beispiel/%s.git",\n  "slug" : "beispiel/%s"\n}\n' \
    "$3" "$4" "$1" "$2" "$1" "$1" > "$POOL/archive/$1.json"
}
if [ -n "$GHMODE" ]; then
  archive_record fotoarchiv PUBLIC 2025-11-03T18:12:00Z werkstatt-mac
  archive_record vereinsseite PRIVATE 2026-02-14T09:05:00Z werkstatt-mac
  archive_record "$LONG" PRIVATE 2025-06-20T16:40:00Z buero-mac
  [ -d "$PROJ/$LONG" ] || make_repo "$LONG"
fi

# 5. Starten (Fenstergröße und Fenster-Wiederherstellung des Debug-Builds zurücksetzen), Fenster suchen, aufnehmen
defaults delete dev.relaybox.mac.debug "NSWindow Frame main" >/dev/null 2>&1 || true
# PROJECTS= in <Pool>-config nennt denselben Ordner; ohne die Variable lässt er sich in der App ändern
[ "$PROJECTS_FROM_FILE" = 1 ] && unset RELAYBOX_PROJECTS
if [ "$NO_POOL" = 1 ]; then
  : > "$POOL-config-leer"
  export RELAYBOX_CONFIG="$POOL-config-leer"
  unset RELAYBOX_POOL RELAYBOX_PROJECTS
fi
"$APP" -ApplePersistenceIgnoreState YES > "$WORK/app.log" 2>&1 &
PID=$!
trap 'kill "$PID" 2>/dev/null || true; wait "$PID" 2>/dev/null || true' EXIT
WID=""
for _ in $(seq 1 30); do
  sleep 0.5
  WID=$("$FID" "$PID" 2>/dev/null || true)
  [ -n "$WID" ] && break
done
[ -n "$WID" ] || { echo "Kein Fenster der App gefunden (Protokoll: $WORK/app.log)." >&2; exit 1; }
osascript -e "tell application \"System Events\" to set frontmost of (first process whose unix id is $PID) to true" >/dev/null 2>&1 || true
sleep "$WAIT"
if [ -n "$TITLE" ]; then
  TITLES=("$TITLE")
  if [ "$(printf '%s' "$TITLE" | tr '[:upper:]' '[:lower:]')" = einstellungen ]; then
    # macOS nennt das Einstellungsfenster nach dem gewählten Reiter: die Reiter-Namen aus SettingsView.swift
    while IFS= read -r tab; do
      [ -n "$tab" ] && TITLES+=("$tab")
    done <<< "$(sed -n 's/.*tabItem { Label("\([^"]*\)".*/\1/p' "$ROOT/App/Mac/SettingsView.swift")"
  fi
  WID=""
  for _ in $(seq 1 10); do
    WID=$("$FID" "$PID" "${TITLES[@]}" 2>/dev/null || true)
    [ -n "$WID" ] && break
    sleep 0.5
  done
  [ -n "$WID" ] || { echo "Kein Fenster mit „${TITLE}“ im Titel gefunden." >&2; exit 1; }
else
  WID=$("$FID" "$PID")
fi
screencapture -x -o -l "$WID" "$OUT"
grep "Relaybox (Debug):" "$WORK/app.log" >&2 || true
SIZE=$(sips -g pixelWidth -g pixelHeight "$OUT" 2>/dev/null | awk '/pixel(Width|Height)/ {printf "%s%s", sep, $2; sep="x"}')
echo "Bild: $OUT ($SIZE Pixel)"
