#!/bin/bash
# Prüft KI und Modell je Rolle und Projekt an den echten Startstellen von rb – mit den KI-Attrappen aus
# scripts/pruef-attrappen/ki statt echter KI-CLIs, in einem Test-Pool, der danach wieder gelöscht wird.
#
# Nutzung: scripts/pruefe-modelle.sh [--rb <Pfad zu rb>] [--behalten]
#   --rb        dieses rb nehmen (sonst: swift build --product rb, dann .build/debug/rb)
#   --behalten  den Test-Ordner nicht löschen (zum Nachsehen)
#
# Sicher: Es startet nie eine echte KI – der Ordner mit den Attrappen steht vorn im PATH, daneben nur /usr/bin und
# /bin. HOME, Pool, Projekte und Konfiguration liegen im Test-Ordner (RELAYBOX_*), git hat eine eigene Konfiguration.
# Braucht nur bash, git und die üblichen Werkzeuge (grep, sed, awk, tr, cmp) – läuft auf macOS und Linux.
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
RB=""
KEEP=0
while [ $# -gt 0 ]; do
  case "$1" in
    --rb) RB=${2:?--rb braucht einen Pfad}; shift 2 ;;
    --behalten) KEEP=1; shift ;;
    -h|--help) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unbekannt: $1" >&2; exit 2 ;;
  esac
done

if [ -z "$RB" ]; then
  echo "Baue rb …"
  (cd "$ROOT" && swift build --product rb -q) || { echo "rb ließ sich nicht bauen." >&2; exit 1; }
  RB="$ROOT/.build/debug/rb"
fi
case "$RB" in /*) ;; *) RB="$PWD/$RB" ;; esac
[ -x "$RB" ] || { echo "rb fehlt: $RB" >&2; exit 1; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/relaybox-modelle.XXXXXX")
WORK=$(cd "$WORK" && pwd -P)
if [ "$KEEP" = 1 ]; then echo "Test-Ordner: $WORK"; else trap 'rm -rf "$WORK"' EXIT; fi
POOL="$WORK/pool"
PROJ="$WORK/projekte"
mkdir -p "$WORK/home" "$POOL" "$PROJ"

export HOME="$WORK/home" RELAYBOX_POOL="$POOL" RELAYBOX_PROJECTS="$PROJ" RELAYBOX_CONFIG="$WORK/config"
export RELAYBOX_STATE="$WORK/state" RELAYBOX_DIENST_CONFIG="$WORK/dienst" NO_COLOR=1
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$WORK/gitconfig"
export PATH="$ROOT/scripts/pruef-attrappen/ki:$ROOT/scripts/pruef-attrappen:/usr/bin:/bin"
export KI_ATTRAPPE_LOG="$WORK/ki.log"
unset KI_ATTRAPPE_EXIT KI_ATTRAPPE_AUSGABE
printf '[user]\n\tname = Beispiel\n\temail = beispiel@example.invalid\n[init]\n\tdefaultBranch = main\n' > "$GIT_CONFIG_GLOBAL"
printf 'POOL="%s"\nPROJECTS="%s"\nMACHINE="testrechner"\n' "$POOL" "$PROJ" > "$RELAYBOX_CONFIG"
ORG="$POOL/organize.json"
OUT="$WORK/ausgabe"
SEP=$(printf '\001')

# --- Werkzeuge -----------------------------------------------------------------------------------------------------

PASS=0
FAIL=0
CODE=0
STEP=""

# rb in einem Projektordner aufrufen; Eingabe aus $INPUT (Standard: keine – Fragen bekommen „Ende der Eingabe“)
INPUT=""
rbin() {  # <Projekt> <Argumente …>
  local dir="$PROJ/$1"
  shift
  : > "$KI_ATTRAPPE_LOG"
  if [ -n "$INPUT" ]; then
    (cd "$dir" && printf '%s' "$INPUT" | "$RB" "$@") > "$OUT" 2>&1
  else
    (cd "$dir" && "$RB" "$@" < /dev/null) > "$OUT" 2>&1
  fi
  CODE=$?
}

ok()   { PASS=$((PASS + 1)); }
bad()  {
  FAIL=$((FAIL + 1))
  echo "✗ $STEP: $1"
  sed 's/^/    | /' "$OUT" | head -25
  if [ -s "$KI_ATTRAPPE_LOG" ]; then
    echo "    Attrappe:"
    tr '\0' ' ' < "$KI_ATTRAPPE_LOG" | cut -c1-160 | sed 's/^/    > /' | head -8
  fi
}
step() { STEP=$1; }

# die Programme, die die Attrappe gesehen hat, eins je Zeile
calls() { grep -a '^--- ' "$KI_ATTRAPPE_LOG" | sed 's/^--- //'; }
expect_exit()  { if [ "$CODE" = "$1" ]; then ok; else bad "Exit $CODE statt $1"; fi; }
expect_ran()   { if [ "$(calls | tr '\n' ' ')" = "$1 " ]; then ok; else bad "Aufrufe „$(calls | tr '\n' ' ')“ statt genau „$1“"; fi; }
expect_first() { if [ "$(calls | head -1)" = "$1" ]; then ok; else bad "zuerst lief „$(calls | head -1)“ statt „$1“"; fi; }
expect_not_ran() { if calls | grep -qx "$1"; then bad "„$1“ lief"; else ok; fi; }
expect_nothing_ran() { if [ -s "$KI_ATTRAPPE_LOG" ]; then bad "eine Attrappe lief"; else ok; fi; }
expect_out()   { if grep -qF -- "$1" "$OUT"; then ok; else bad "Ausgabe ohne „$1“"; fi; }
expect_not_out() { if grep -qF -- "$1" "$OUT"; then bad "Ausgabe mit „$1“"; else ok; fi; }
# zwei Argumente direkt nacheinander (z. B. --model opus), wie die Attrappe sie bekam
has_pair() {
  tr '\0' "$SEP" < "$KI_ATTRAPPE_LOG" | grep -q -e "$SEP$1$SEP$2$SEP" -e "^$1$SEP$2$SEP"
}
has_arg() {
  tr '\0' "$SEP" < "$KI_ATTRAPPE_LOG" | grep -q -e "$SEP$1$SEP" -e "^$1$SEP"
}
expect_pair()  { if has_pair "$1" "$2"; then ok; else bad "kein „$1 $2“ beim Start"; fi; }
expect_no_model() {
  if has_arg --model || has_arg -m; then bad "ein Modell wurde mitgegeben"; else ok; fi
}
# organize.json ohne Leerraum (so hängen die Prüfungen nicht an der Einrückung, die Foundation schreibt)
org_compact() { [ -f "$ORG" ] && tr -d ' \t\n\r' < "$ORG"; }
# der Inhalt von „cli“ (ein Objekt ohne weitere Ebene)
cli_block() { org_compact | sed -n 's/.*"cli":\({[^}]*}\).*/\1/p'; }
expect_in_org()     { if org_compact | grep -qF -- "$1"; then ok; else bad "organize.json ohne „$1“"; fi; }
expect_not_in_org() { if org_compact | grep -qF -- "$1"; then bad "organize.json mit „$1“"; else ok; fi; }
expect_same_file()  { if cmp -s "$1" "$2"; then ok; else bad "Datei hat sich geändert"; fi; }
expect_same_text()  { if [ "$1" = "$2" ]; then ok; else bad "„$3“ hat sich geändert"; fi; }

# --- Test-Pool: zwei Projekte, ein paar Vorhaben -------------------------------------------------------------------

for p in wetterstation rezeptbuch; do
  git init -q "$PROJ/$p"
  (cd "$PROJ/$p" && printf '# %s\n' "$p" > README.md && git add README.md && git commit -qm "Erster Stand")
  "$RB" projekt add "$PROJ/$p" > /dev/null || { echo "Projekt $p ließ sich nicht anlegen." >&2; exit 1; }
done
(cd "$PROJ/wetterstation" && "$RB" neu "Regenmenge" > /dev/null && "$RB" neu "Windrichtung" > /dev/null)
(cd "$PROJ/rezeptbuch" && "$RB" neu "Einkaufsliste" > /dev/null && "$RB" neu "Portionen" > /dev/null)
W2=$(cd "$PROJ/wetterstation" && "$RB" ideen < /dev/null | grep -o 'V-[0-9]*' | sed -n 2p)
R2=$(cd "$PROJ/rezeptbuch" && "$RB" ideen < /dev/null | grep -o 'V-[0-9]*' | sed -n 2p)
[ -n "$W2" ] && [ -n "$R2" ] || { echo "Vorhaben im Test-Pool fehlen." >&2; exit 1; }

# für alle Projekte: Claude Code baut, ChatGPT (Codex) prüft (erst agy, damit „cli“ sicher in der Datei steht)
"$RB" antriebe setzen bauen agy > /dev/null && "$RB" antriebe setzen bauen claude > /dev/null \
  && "$RB" antriebe setzen pruefen codex > /dev/null \
  || { echo "Antriebe ließen sich nicht setzen." >&2; exit 1; }

# --- KI je Projekt -------------------------------------------------------------------------------------------------

step "setzen bauen codex -p wetterstation"
CLI_BEFORE=$(cli_block)
[ -n "$CLI_BEFORE" ] || { echo "organize.json ohne cli – der Test-Pool stimmt nicht." >&2; exit 1; }
rbin rezeptbuch antriebe setzen bauen codex -p wetterstation
expect_exit 0
expect_out "In wetterstation läuft Bauen mit ChatGPT (Codex)"
expect_out "Zweit-KI-Prüfung auf Claude Code umgestellt"
expect_same_text "$CLI_BEFORE" "$(cli_block)" "cli"
expect_in_org '"bauen":"codex"'

step "rb start in wetterstation nimmt die KI des Projekts"
rbin wetterstation start "Probe"
expect_exit 0
expect_ran codex
expect_no_model
expect_out "KI: ChatGPT (Codex) (eingestellt für Bauen in wetterstation)"

step "rb start in rezeptbuch nimmt die KI aller Projekte"
rbin rezeptbuch start "Probe"
expect_exit 0
expect_ran claude
expect_not_out "eingestellt für Bauen"

step "eine genannte KI geht vor"
rbin wetterstation claude "Probe"
expect_ran claude
rbin wetterstation ausarbeiten "$W2" --mit agy
expect_first agy

step "rb pruefen nimmt den umgestellten Prüfer des Projekts"
rbin wetterstation pruefen "$W2"
expect_ran claude
expect_not_ran codex
expect_out "entwickelt mit codex"

step "Prüfer vom Hersteller der Bau-KI des Projekts"
cp "$ORG" "$WORK/vorher.json"
rbin wetterstation antriebe setzen pruefen codex -p wetterstation
expect_exit 2
expect_out "Prüfen muss in wetterstation eine KI eines anderen Herstellers sein als Bauen"
expect_same_file "$WORK/vorher.json" "$ORG"

step "Design-Regel je Projekt"
rbin wetterstation antriebe setzen design claude -p wetterstation
expect_exit 2
expect_same_file "$WORK/vorher.json" "$ORG"

step "wie-alle ohne -p, Schalter mit -p"
rbin wetterstation antriebe setzen bauen wie-alle
expect_exit 2
expect_out "„wie-alle“ gibt es nur mit -p <Projekt>."
rbin wetterstation antriebe setzen auto-merge an -p wetterstation
expect_exit 2
expect_out "gelten für alle Projekte"
expect_same_file "$WORK/vorher.json" "$ORG"

step "Doku je Projekt"
rbin wetterstation antriebe setzen doku copilot
expect_exit 2
expect_same_file "$WORK/vorher.json" "$ORG"
rbin wetterstation antriebe setzen doku bau-ki -p wetterstation
expect_exit 0
expect_in_org '"doku":"bau-ki"'
rbin wetterstation antriebe setzen doku wie-alle -p wetterstation
expect_exit 0
expect_not_in_org '"doku"'

step "wie-alle nimmt den Eintrag und den nun überflüssigen Prüfer mit"
rbin wetterstation antriebe setzen bauen wie-alle -p wetterstation
expect_exit 0
expect_out "nutzt für Bauen wieder die KI aller Projekte (Claude Code)"
expect_out "Prüfen läuft dort wieder wie in allen Projekten (ChatGPT (Codex))"
expect_not_in_org '"kiJeProjekt"'
rbin wetterstation antriebe -p wetterstation
expect_not_out "abweichend von allen Projekten"

step "setzen ohne -p im Projektordner gilt für alle Projekte"
rbin wetterstation antriebe setzen bauen agy
expect_exit 0
expect_out "Nur für wetterstation ändern: rb antriebe setzen bauen agy -p wetterstation"
expect_not_in_org '"kiJeProjekt"'
expect_in_org '"develop":"agy"'
rbin wetterstation antriebe setzen bauen claude
expect_exit 0

step "eine KI im Projekt, die nicht geht"
rbin wetterstation antriebe setzen bauen codex -p wetterstation
cp "$ORG" "$WORK/gut.json"
sed 's/"bauen" *: *"codex"/"bauen": "neue-ki"/' "$WORK/gut.json" > "$ORG"
rbin wetterstation start "Probe"
expect_exit 1
expect_out "Für Bauen ist in wetterstation eine KI eingetragen, die hier nicht geht („neue-ki“)"
expect_nothing_ran
rbin wetterstation pruefen "$W2"
expect_exit 1
expect_out "--entwickelt-mit"
expect_nothing_ran
rbin wetterstation codex "Probe"
expect_exit 0
expect_ran codex
cp "$WORK/gut.json" "$ORG"

# --- Modell ----------------------------------------------------------------------------------------------------------

step "modell bauen opus im Projektordner ohne -p gilt für alle Projekte"
rbin rezeptbuch antriebe modell bauen opus
expect_exit 0
expect_in_org '"modelle"'
expect_not_in_org '"modelleJeProjekt"'
rbin rezeptbuch start "Probe"
expect_ran claude
expect_pair --model opus
expect_out "Modell: opus (eingestellt für Bauen)"

step "das Modell folgt der KI des Projekts"
rbin wetterstation start "Probe"
expect_ran codex
expect_no_model

step "Modell nur für ein Projekt"
rbin rezeptbuch antriebe modell bauen sonnet -p rezeptbuch
expect_exit 0
rbin rezeptbuch start "Probe"
expect_pair --model sonnet
rbin wetterstation claude "Probe"
expect_pair --model opus

step "--modell geht vor"
rbin rezeptbuch start "Probe" --modell haiku
expect_ran claude
expect_pair --model haiku
expect_out "Modell: haiku (--modell)"

step "Modell für eine genannte KI"
rbin rezeptbuch antriebe modell bauen gpt-x --ki codex
expect_exit 0
rbin rezeptbuch codex "Probe"
expect_ran codex
expect_pair -m gpt-x

step "modell -p ohne --ki schreibt für die Bau-KI des Projekts"
rbin wetterstation antriebe modell bauen o3 -p wetterstation
expect_exit 0
expect_in_org '"modelleJeProjekt":{'
expect_in_org '"bauen":{"codex":"o3"}'
rbin wetterstation start "Probe"
expect_pair -m o3

step "rb pruefen nimmt das Modell des umgestellten Prüfers"
rbin wetterstation antriebe modell pruefen fable -p wetterstation
expect_exit 0
rbin wetterstation pruefen "$W2"
expect_ran claude
expect_pair --model fable

step "wie-alle ohne -p beim Modell"
cp "$ORG" "$WORK/vorher.json"
rbin wetterstation antriebe modell bauen wie-alle
expect_exit 2
expect_same_file "$WORK/vorher.json" "$ORG"

step "ein ungültig gespeicherter Modellname"
cp "$ORG" "$WORK/gut.json"
sed 's/"codex" *: *"gpt-x"/"codex": "a b"/' "$WORK/gut.json" > "$ORG"
rbin rezeptbuch codex "Probe"
expect_exit 1
expect_out "ungültiger Modellname gespeichert"
expect_out "rb antriebe modell bauen <Modell> --ki codex"
expect_nothing_ran
rbin rezeptbuch start "Probe"
expect_exit 0
expect_ran claude
cp "$WORK/gut.json" "$ORG"

step "die KI lehnt das Modell ab: Hinweis, kein zweiter Versuch"
KI_ATTRAPPE_EXIT=1 rbin rezeptbuch start "Probe"
expect_ran claude
expect_out "Hinweis: Claude Code wurde mit dem Modell „sonnet“ gestartet (eingestellt für Bauen in rezeptbuch)"
expect_out "rb antriebe modell bauen <Modell> -p rezeptbuch"
KI_ATTRAPPE_EXIT=1 rbin rezeptbuch codex "Probe"
expect_ran codex
expect_out "--ki codex"

# --- Copilot: der Hersteller aus dem Modellnamen ----------------------------------------------------------------------

step "Copilot mit Claude-Modell: Rückfrage vor der Prüfung"
rbin rezeptbuch copilot "$R2" --modell claude-sonnet-4
expect_ran copilot
expect_pair --model claude-sonnet-4
INPUT="n
"
rbin rezeptbuch pruefen "$R2"
expect_out "Wurde das Modell in der Sitzung gewechselt?"
expect_ran codex
INPUT="j
"
rbin rezeptbuch pruefen "$R2"
expect_exit 2
expect_out "bitte angeben, welcher Hersteller gebaut hat"
expect_nothing_ran
INPUT=""

echo
if [ "$FAIL" = 0 ]; then
  echo "✓ KI und Modell je Rolle und Projekt: $PASS Prüfungen bestanden."
  exit 0
fi
echo "✗ $FAIL von $((PASS + FAIL)) Prüfungen fehlgeschlagen."
exit 1
