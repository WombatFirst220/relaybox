#!/bin/bash
# Prüft `rb doku` an den echten Stellen von rb – mit den KI-Attrappen aus scripts/pruef-attrappen/ki statt echter
# KI-CLIs, in einem Test-Pool mit Test-Repos, der danach wieder gelöscht wird: Überblick, Schreiben (Datei, Notiz,
# Meldung), Rückfragen (erste Doku, von Hand geändert, noch in Arbeit), eine Doku-KI, die etwas verändert, die Doku-KI
# des Projekts, ansehen, Ordner und „wann“; die Doku nach bestandener Prüfung (fragen, immer, nie, scheitert,
# zurückgegeben, gesperrt) und der Hinweis bei rb fertig; die Feature-Doku (ohne KI zusammengesetzt, aufgefrischt nach
# einer Vorhaben-Doku und mit rb doku auffrischen, der Überblick von der Doku-KI mit rb doku F-Nr); die Doku-Zeile in
# rb show und der Hinweis auf die Feature-Doku im Backlog-Spiegel.
#
# Nutzung: scripts/pruefe-doku.sh [--rb <Pfad zu rb>] [--behalten]
#   --rb        dieses rb nehmen (sonst: swift build --product rb, dann .build/debug/rb)
#   --behalten  den Test-Ordner nicht löschen (zum Nachsehen)
#
# Sicher: Es startet nie eine echte KI – der Ordner mit den Attrappen steht vorn im PATH, daneben nur /usr/bin und
# /bin. HOME, Pool, Projekte und Konfiguration liegen im Test-Ordner (RELAYBOX_*), git hat eine eigene Konfiguration.
# Braucht nur bash, git und die üblichen Werkzeuge (grep, sed, tr, cmp, find) – läuft auf macOS und Linux.
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
RB=""
KEEP=0
while [ $# -gt 0 ]; do
  case "$1" in
    --rb) RB=${2:?--rb braucht einen Pfad}; shift 2 ;;
    --behalten) KEEP=1; shift ;;
    -h|--help) sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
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

WORK=$(mktemp -d "${TMPDIR:-/tmp}/relaybox-doku.XXXXXX")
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
unset KI_ATTRAPPE_EXIT KI_ATTRAPPE_AUSGABE KI_ATTRAPPE_DATEI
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

calls() { grep -a '^--- ' "$KI_ATTRAPPE_LOG" | sed 's/^--- //'; }
expect_exit()  { if [ "$CODE" = "$1" ]; then ok; else bad "Exit $CODE statt $1"; fi; }
expect_ran()   { if [ "$(calls | tr '\n' ' ')" = "$1 " ]; then ok; else bad "Aufrufe „$(calls | tr '\n' ' ')“ statt genau „$1“"; fi; }
expect_nothing_ran() { if [ -s "$KI_ATTRAPPE_LOG" ]; then bad "eine Attrappe lief"; else ok; fi; }
expect_out()   { if grep -qF -- "$1" "$OUT"; then ok; else bad "Ausgabe ohne „$1“"; fi; }
expect_not_out() { if grep -qF -- "$1" "$OUT"; then bad "Ausgabe mit „$1“"; else ok; fi; }
has_pair() {
  tr '\0' "$SEP" < "$KI_ATTRAPPE_LOG" | grep -q -e "$SEP$1$SEP$2$SEP" -e "^$1$SEP$2$SEP"
}
has_arg() {
  tr '\0' "$SEP" < "$KI_ATTRAPPE_LOG" | grep -q -e "$SEP$1$SEP" -e "^$1$SEP"
}
expect_pair()  { if has_pair "$1" "$2"; then ok; else bad "kein „$1 $2“ beim Start"; fi; }
expect_arg()   { if has_arg "$1"; then ok; else bad "kein „$1“ beim Start"; fi; }
expect_file()  { if [ -f "$1" ]; then ok; else bad "Datei fehlt: ${1#$WORK/}"; fi; }
expect_no_file() { if [ -e "$1" ]; then bad "Datei da: ${1#$WORK/}"; else ok; fi; }
expect_same_file() { if cmp -s "$1" "$2"; then ok; else bad "Datei hat sich geändert: ${2#$WORK/}"; fi; }
# die Notizen eines Projekts im Pool (alle Vorhaben-Dateien zusammen)
notes_of() { cat "$POOL/projects/$1/tasks/"*.json 2>/dev/null; }
expect_note()  { if notes_of "$1" | grep -qF -- "$2"; then ok; else bad "keine Notiz „$2“ in $1"; fi; }
note_count()   { notes_of "$1" | grep -oF -- "$2" | wc -l | tr -d ' '; }
# was git im Projekt als geändert oder neu sieht, eine Zeile je Datei
changes() { (cd "$PROJ/$1" && git status --porcelain --untracked-files=all); }

# die Antwort der Doku-Attrappe: Arbeitsordner und die vier Abschnitte (und das Urteil, falls sie prüfen soll)
answer() {  # <Projekt>
  printf 'ORDNER: %s\nERGEBNIS: OK Attrappe\n## Ziel\nMesswerte sollen als Diagramm erscheinen.\n## Fachliche Beschreibung\nEin Diagramm zeigt die Werte.\n## Technische Umsetzung\nEine neue Ansicht zeichnet die Werte.\n## Offene Punkte\nKeine.\n' "$PROJ/$1"
}

# --- Test-Pool: zwei Projekte, ein paar Vorhaben -------------------------------------------------------------------

for p in wetterstation rezeptbuch; do
  git init -q "$PROJ/$p"
  (cd "$PROJ/$p" && printf '# %s\n' "$p" > README.md && git add README.md && git commit -qm "Erster Stand")
  "$RB" projekt add "$PROJ/$p" > /dev/null || { echo "Projekt $p ließ sich nicht anlegen." >&2; exit 1; }
done
# legt ein Vorhaben an und gibt seine Nummer aus (aus der Antwort von rb neu, nicht aus einer Liste)
new_in() {  # <Projekt> <Titel>
  (cd "$PROJ/$1" && "$RB" neu "$2" < /dev/null) | grep -o 'V-[0-9]*' | head -1
}
W1=$(new_in wetterstation "Messwerte als Diagramm")
W2=$(new_in wetterstation "Export als CSV")
R1=$(new_in rezeptbuch "Einkaufsliste")
[ -n "$W1" ] && [ -n "$W2" ] && [ -n "$R1" ] || { echo "Vorhaben im Test-Pool fehlen." >&2; exit 1; }
# für alle Projekte: Claude Code baut (und dokumentiert damit), ChatGPT (Codex) prüft
"$RB" antriebe setzen bauen claude > /dev/null && "$RB" antriebe setzen pruefen codex > /dev/null \
  || { echo "Antriebe ließen sich nicht setzen." >&2; exit 1; }
DOC="$PROJ/wetterstation/docs/vorhaben/$W1-messwerte-als-diagramm.md"
export KI_ATTRAPPE_AUSGABE
KI_ATTRAPPE_AUSGABE=$(answer wetterstation)

# --- rb doku: Überblick und Schreiben -------------------------------------------------------------------------------

step "Überblick ohne Fertiges"
rbin rezeptbuch doku
expect_exit 0
expect_out "Doku · rezeptbuch"
expect_out "Noch nichts zu dokumentieren – die Doku entsteht, wenn ein Vorhaben geprüft oder fertig ist."
expect_nothing_ran

(cd "$PROJ/wetterstation" && "$RB" fertig "$W1" > /dev/null)
step "Überblick mit einem fertigen Vorhaben"
rbin wetterstation doku
expect_exit 0
expect_out "(Ordner: docs · nach bestandener Prüfung: fragen · KI: Claude Code)"
expect_out "$W1   Messwerte als Diagramm"
expect_out "fehlt"
expect_not_out "$W2 "
expect_out "Schreiben lassen: rb doku <V-Nr|F-Nr>"
expect_nothing_ran

step "erste Doku: ohne Antwort nichts geschrieben"
rbin wetterstation doku "$W1"
expect_exit 1
expect_out "Die Doku wird Teil des Projekts „wetterstation“ (Ordner docs/)"
expect_nothing_ran
expect_no_file "$PROJ/wetterstation/docs"

step "erste Doku: Enter schreibt"
INPUT="
"
rbin wetterstation doku "$W1"
INPUT=""
expect_exit 0
expect_ran claude
expect_out "Doku zu $W1 mit Claude Code …"
expect_out "✓ Doku geschrieben: docs/vorhaben/$W1-messwerte-als-diagramm.md"
expect_out "Sie gehört zum Projekt und reist mit dem nächsten „Stand sichern“."
expect_file "$DOC"
expect_arg --disallowedTools
expect_note wetterstation "[doku:ok:claude] docs"
if [ "$(changes wetterstation)" = "?? docs/vorhaben/$W1-messwerte-als-diagramm.md" ]; then ok; else bad "git sieht: $(changes wetterstation)"; fi
if head -1 "$DOC" | grep -q '^<!-- relaybox-doku: vorhaben='; then ok; else bad "erste Zeile ohne Kennzeichen"; fi
if grep -q '^## Prüfergebnisse' "$DOC" && grep -q 'Messwerte sollen als Diagramm erscheinen.' "$DOC"; then ok; else bad "Aufbau der Datei"; fi
rbin wetterstation show "$W1"
expect_out "Doku geschrieben (Claude Code): docs/vorhaben/$W1-messwerte-als-diagramm.md"
expect_out "Doku: docs/vorhaben/$W1-messwerte-als-diagramm.md ("
rbin wetterstation show "$W2"
expect_not_out "Doku:"

step "zweites Schreiben ohne Änderung von Hand: keine Frage"
rbin wetterstation doku "$W1"
expect_exit 0
expect_ran claude
expect_not_out "von Hand geändert"
expect_not_out "Fortfahren?"

step "von Hand geändert: ohne Antwort bleibt sie"
printf 'Von Hand ergänzt.\n' >> "$DOC"
cp "$DOC" "$WORK/hand.md"
rbin wetterstation doku "$W1"
expect_exit 1
expect_out "Die Doku zu $W1 wurde von Hand geändert (docs/vorhaben/$W1-messwerte-als-diagramm.md). Neu schreiben lassen?"
expect_out "Die Doku zu $W1 wurde von Hand geändert – sie bleibt, wie sie ist."
expect_nothing_ran
expect_same_file "$WORK/hand.md" "$DOC"

step "von Hand geändert: j schreibt neu"
INPUT="j
"
rbin wetterstation doku "$W1"
INPUT=""
expect_exit 0
expect_ran claude
if grep -q 'Von Hand ergänzt' "$DOC"; then bad "die Änderung von Hand ist noch da"; else ok; fi

step "von Hand geändert: --neu ohne Frage"
printf 'Wieder von Hand.\n' >> "$DOC"
rbin wetterstation doku "$W1" --neu
expect_exit 0
expect_ran claude
expect_not_out "Neu schreiben lassen?"

step "die Doku-KI legt eine Datei an: keine Doku, Notiz, Exit 1"
cp "$DOC" "$WORK/vorher.md"
FEHLER_VORHER=$(note_count wetterstation "[doku:fehler:claude]")
KI_ATTRAPPE_DATEI="$PROJ/wetterstation/notiz.txt" rbin wetterstation doku "$W1"
expect_exit 1
expect_ran claude
expect_out "Die Doku-KI hat Dateien im Projekt verändert, obwohl sie nur lesen sollte (notiz.txt)."
expect_file "$PROJ/wetterstation/notiz.txt"
expect_same_file "$WORK/vorher.md" "$DOC"
if [ "$(note_count wetterstation "[doku:fehler:claude]")" -gt "$FEHLER_VORHER" ]; then ok; else bad "keine Notiz [doku:fehler:claude]"; fi
rm -f "$PROJ/wetterstation/notiz.txt"

step "die Doku-KI endet mit einem Fehler"
KI_ATTRAPPE_EXIT=3 rbin wetterstation doku "$W1"
expect_exit 1
expect_out "Claude Code ist mit einem Fehler beendet worden"

step "noch in Arbeit: ohne Antwort nichts"
rbin wetterstation doku "$W2"
expect_exit 1
expect_out "$W2 ist noch in Arbeit. Trotzdem dokumentieren? [j/N]"
expect_nothing_ran

step "Copilot dokumentiert nicht"
rbin wetterstation doku "$W1" --mit copilot
expect_exit 1
expect_out "GitHub Copilot kann Relaybox nicht auf „nur lesen“ stellen"
expect_out ": rb antriebe setzen doku <KI>"
expect_nothing_ran

step "--mit und --modell gehen vor"
rbin wetterstation doku "$W1" --mit codex --modell gpt-5
expect_exit 0
expect_ran codex
expect_pair -s read-only
expect_pair -m gpt-5
expect_out "Doku zu $W1 mit ChatGPT (Codex) (Modell gpt-5) …"

# --- die Doku-KI des Projekts ---------------------------------------------------------------------------------------

step "eigene Doku-KI im Projekt"
"$RB" antriebe setzen doku agy -p wetterstation > /dev/null
rbin wetterstation doku "$W1"
expect_exit 0
expect_ran agy
expect_pair --mode plan
rbin wetterstation doku
expect_out "KI: Antigravity (Gemini), nur hier"

step "im anderen Projekt die Doku-KI aller Projekte"
(cd "$PROJ/rezeptbuch" && "$RB" fertig "$R1" > /dev/null)
KI_ATTRAPPE_AUSGABE=$(answer rezeptbuch)
INPUT="
"
rbin rezeptbuch doku "$R1"
INPUT=""
expect_exit 0
expect_ran claude
expect_file "$PROJ/rezeptbuch/docs/vorhaben/$R1-einkaufsliste.md"
KI_ATTRAPPE_AUSGABE=$(answer wetterstation)

step "bau-ki: die Bau-KI des Projekts dokumentiert"
"$RB" antriebe setzen bauen codex -p wetterstation > /dev/null
"$RB" antriebe setzen doku bau-ki -p wetterstation > /dev/null
rbin wetterstation doku "$W1"
expect_exit 0
expect_ran codex
expect_pair -s read-only
"$RB" antriebe setzen bauen wie-alle -p wetterstation > /dev/null
"$RB" antriebe setzen doku wie-alle -p wetterstation > /dev/null

# --- ansehen, Überblick, Ordner, wann -------------------------------------------------------------------------------

step "rb doku zeigen"
rbin wetterstation doku zeigen "$W1"
expect_exit 0
expect_out "# $W1 · Messwerte als Diagramm"
expect_not_out "relaybox-doku"
rbin wetterstation doku zeigen "$W2"
expect_exit 1
expect_out "Zu $W2 gibt es noch keine Doku – schreiben lassen: rb doku $W2"

step "Überblick nach dem Schreiben"
rbin wetterstation doku
expect_exit 0
expect_out "docs/vorhaben/$W1-messwerte-als-diagramm.md"
expect_out "✓ "

step "rb doku ordner"
rbin wetterstation doku ordner ../aussen
expect_exit 2
expect_out "Der Doku-Ordner muss im Projekt liegen"
rbin wetterstation doku ordner doku/
expect_exit 0
expect_out "Gespeichert: Die Doku von wetterstation liegt unter doku/."
expect_out "Die vorhandenen Dokus bleiben unter docs/ – verschiebe sie bei Bedarf selbst"
rbin wetterstation doku
expect_out "(Ordner: doku · "
expect_out "nicht hier"
expect_out "auf diesem Rechner nicht im Doku-Ordner"
rbin wetterstation show "$W1"
expect_out "– auf diesem Rechner noch nicht da (Stand holen)"
rbin wetterstation doku ordner docs
expect_exit 0
expect_not_out "Die vorhandenen Dokus bleiben"

step "rb doku wann"
rbin wetterstation doku wann immer
expect_exit 0
expect_out "Gespeichert: Nach bestandener Prüfung schreibt rb die Doku ohne Rückfrage."
if tr -d ' \n' < "$ORG" | grep -qF '"dokuWann":{"wetterstation":"immer"}'; then ok; else bad "organize.json ohne dokuWann"; fi
rbin wetterstation doku
expect_out "nach bestandener Prüfung: immer"
rbin wetterstation doku wann manchmal
expect_exit 2
rbin wetterstation doku wann fragen
expect_exit 0
if grep -qF 'dokuWann' "$ORG"; then bad "dokuWann bleibt nach „fragen“"; else ok; fi

# --- nach bestandener Prüfung (RF-93) --------------------------------------------------------------------------------

new_item() { new_in wetterstation "$1"; }
doc_of() { ls "$PROJ/wetterstation/docs/vorhaben/$1-"*.md 2>/dev/null | head -1; }
expect_doc()    { if [ -n "$(doc_of "$1")" ]; then ok; else bad "keine Doku zu $1"; fi; }
expect_no_doc() { if [ -n "$(doc_of "$1")" ]; then bad "Doku zu $1 geschrieben"; else ok; fi; }

step "bestanden + fragen + Enter: Doku"
P1=$(new_item "Zeitzone anzeigen")
INPUT="

"
rbin wetterstation pruefen "$P1"
INPUT=""
expect_exit 0
expect_ran "codex claude"
expect_out "Prüfung bestanden – $P1 jetzt als Fertig markieren?"
expect_out "Doku zu $P1 jetzt von Claude Code schreiben lassen? [J/n]"
expect_out "✓ Doku geschrieben: docs/vorhaben/$P1-zeitzone-anzeigen.md"
expect_doc "$P1"

step "bestanden + fragen + n: keine Doku, nur die Zeile"
P2=$(new_item "Luftdruck")
INPUT="
n
"
rbin wetterstation pruefen "$P2"
INPUT=""
expect_exit 0
expect_ran codex
expect_out "Doku: rb doku $P2"
expect_no_doc "$P2"

step "bestanden + fragen ohne Terminal: nein"
P3=$(new_item "Taupunkt")
rbin wetterstation pruefen "$P3" --auto
expect_exit 0
expect_ran codex
expect_out "Doku zu $P3 jetzt von Claude Code schreiben lassen?"
expect_out "Doku: rb doku $P3"
expect_no_doc "$P3"

step "immer + --auto: Doku ohne Frage"
"$RB" -p wetterstation doku wann immer > /dev/null
P4=$(new_item "Windböen")
rbin wetterstation pruefen "$P4" --auto
expect_exit 0
expect_ran "codex claude"
expect_not_out "schreiben lassen?"
expect_doc "$P4"

step "nie: die Doku-KI läuft nicht"
"$RB" -p wetterstation doku wann nie > /dev/null
P5=$(new_item "Sonnenstunden")
rbin wetterstation pruefen "$P5" --auto
expect_exit 0
expect_ran codex
expect_out "Doku: rb doku $P5"
expect_no_doc "$P5"
rbin wetterstation fertig "$P5"
expect_not_out "Doku fehlt"

step "die Doku scheitert: die Prüfung bleibt bestanden"
"$RB" -p wetterstation doku wann immer > /dev/null
P6=$(new_item "Schneehöhe")
FEHLER_VORHER=$(note_count wetterstation "[doku:fehler:claude]")
KI_ATTRAPPE_EXIT_claude=1 rbin wetterstation pruefen "$P6" --auto
expect_exit 0
expect_ran "codex claude"
expect_out "Zweitprüfung bestanden (codex) – als Fertig markiert."
expect_out "Claude Code ist mit einem Fehler beendet worden"
expect_no_doc "$P6"
if [ "$(note_count wetterstation "[doku:fehler:claude]")" -gt "$FEHLER_VORHER" ]; then ok; else bad "keine Notiz [doku:fehler:claude]"; fi
expect_note wetterstation "[pruefung:ok:codex]"
rbin wetterstation show "$P6"
expect_out "Fertig"
expect_out "Zweitprüfung bestanden (codex)"

step "zurückgegeben: keine Doku"
P7=$(new_item "Regenradar")
KI_ATTRAPPE_AUSGABE_codex=$(printf 'ORDNER: %s\nERGEBNIS: ZURUECK Test fehlt\n' "$PROJ/wetterstation") \
  rbin wetterstation pruefen "$P7" --auto
expect_exit 1
expect_ran codex
expect_not_out "Doku"
expect_no_doc "$P7"

step "Doku-KI gesperrt (Copilot baut im Projekt): keine Frage, Zeile mit Grund"
"$RB" antriebe setzen bauen copilot -p wetterstation > /dev/null
P8=$(new_item "Hagel")
rbin wetterstation pruefen "$P8" --auto --entwickelt-mit claude
expect_exit 0
expect_ran agy
expect_out "Doku übersprungen: GitHub Copilot kann Relaybox nicht auf „nur lesen“ stellen – bitte für Dokumentieren eine andere KI wählen. Später: rb doku $P8"
"$RB" antriebe setzen bauen wie-alle -p wetterstation > /dev/null

step "rb fertig: Hinweis, wenn die Doku fehlt oder älter ist"
"$RB" -p wetterstation doku wann fragen > /dev/null
P9=$(new_item "Nebel")
rbin wetterstation fertig "$P9"
expect_exit 0
expect_out "Doku fehlt noch: rb doku $P9"
expect_nothing_ran
rbin wetterstation show "$P9"
expect_out "Doku: fehlt (rb doku $P9)"
rbin wetterstation fertig "$P1"
expect_not_out "Doku"
rbin wetterstation claude "$P1"
rbin wetterstation fertig "$P1"
expect_out "Doku ist älter als der letzte Stand: rb doku $P1"
expect_nothing_ran
rbin wetterstation show "$P1"
expect_out "Doku: veraltet – seit dem "
expect_out "wurde weitergebaut (rb doku $P1)"

# --- Feature-Doku (RF-94) --------------------------------------------------------------------------------------------

# Features entstehen nur im Cockpit und in der App: hier eine Feature-Datei im Test-Pool und zwei Vorhaben dazu
mkdir -p "$POOL/projects/wetterstation/features"
printf '{"id":"feat-doku","number":1,"project":"wetterstation","title":"Auswertung","details":"Alles rund ums Auswerten.","created":"2026-12-16T10:00:00Z","isDiscarded":false}\n' \
  > "$POOL/projects/wetterstation/features/feat-doku.json"
in_feature() {  # <V-Nr>: das Vorhaben gehört danach zum Feature feat-doku
  local file
  file=$(grep -l "\"number\" *: *${1#V-}," "$POOL/projects/wetterstation/tasks/"*.json | head -1)
  awk 'NR == 1 { print; print "  \"featureID\" : \"feat-doku\","; next } { print }' "$file" > "$file.neu" && mv "$file.neu" "$file"
}
FA=$(new_item "Diagramm je Woche")
FB=$(new_item "Diagramm je Monat")
in_feature "$FA"
in_feature "$FB"
FDOC="$PROJ/wetterstation/docs/features/F-1-auswertung.md"
feature_answer() {
  printf 'ORDNER: %s\n## Überblick\nDas Feature wertet die Messwerte aus.\n## Offene Punkte\nKeine.\n' "$PROJ/wetterstation"
}

step "Feature ohne Vorhaben-Doku: Satz, kein Aufruf"
rbin wetterstation doku F-1
expect_exit 1
expect_out "Zu F-1 gibt es noch keine Vorhaben-Doku – erst ein Vorhaben dokumentieren: rb doku <V-Nr>"
expect_nothing_ran
expect_no_file "$FDOC"

step "Vorhaben-Doku legt die Feature-Doku an (ohne KI)"
(cd "$PROJ/wetterstation" && "$RB" fertig "$FA" > /dev/null)
(cd "$PROJ/wetterstation" && git add -A && git commit -qm "Stand vor der Feature-Doku") > /dev/null 2>&1
rbin wetterstation doku "$FA"
expect_exit 0
expect_ran claude
expect_out "Feature-Doku F-1 aufgefrischt: docs/features/F-1-auswertung.md"
expect_file "$FDOC"
if grep -qF "](../vorhaben/$FA-diagramm-je-woche.md)" "$FDOC"; then ok; else bad "Feature-Doku verweist nicht auf die Vorhaben-Doku"; fi
if grep -qF "[F-1 · Auswertung](../features/F-1-auswertung.md)" "$(doc_of "$FA")"; then ok; else bad "Vorhaben-Doku verweist nicht auf die Feature-Doku"; fi
if grep -qF "Noch kein Überblick – schreiben lassen: rb doku F-1" "$FDOC"; then ok; else bad "Feature-Doku ohne Hinweis auf den Überblick"; fi
if [ "$(changes wetterstation | sort | tr '\n' ' ')" = "?? docs/features/F-1-auswertung.md ?? docs/vorhaben/$FA-diagramm-je-woche.md " ]; then ok
else bad "git sieht: $(changes wetterstation | tr '\n' ' ')"; fi

step "Überblick liest nur: nicht aktuell"
(cd "$PROJ/wetterstation" && "$RB" fertig "$FB" > /dev/null)
cp "$FDOC" "$WORK/feature-vorher.md"
rbin wetterstation doku
expect_exit 0
expect_out "nicht aktuell"
expect_out "Auffrischen (ohne KI): rb doku auffrischen"
expect_same_file "$WORK/feature-vorher.md" "$FDOC"

step "rb doku auffrischen"
rbin wetterstation doku auffrischen
expect_exit 0
expect_nothing_ran
expect_out "Feature-Doku F-1 aufgefrischt: docs/features/F-1-auswertung.md"
if grep -qF "2 von 2 Vorhaben fertig · 1 dokumentiert" "$FDOC"; then ok; else bad "Feature-Doku nicht aufgefrischt"; fi
rbin wetterstation doku auffrischen
expect_exit 0
expect_out "Alle Feature-Dokus sind aktuell."
rbin wetterstation doku
expect_not_out "nicht aktuell"
expect_not_out "rb doku auffrischen"

step "rb doku F-1: die Doku-KI schreibt den Überblick"
KI_ATTRAPPE_AUSGABE=$(feature_answer) rbin wetterstation doku F-1
expect_exit 0
expect_ran claude
expect_arg --disallowedTools
expect_out "Doku zu F-1 mit Claude Code …"
expect_out "✓ Doku geschrieben: docs/features/F-1-auswertung.md"
if grep -qF "Das Feature wertet die Messwerte aus." "$FDOC"; then ok; else bad "Überblick fehlt in der Feature-Doku"; fi

step "Auffrischen nach einer weiteren Vorhaben-Doku behält den Überblick"
rbin wetterstation doku "$FB"
expect_exit 0
expect_out "Feature-Doku F-1 aufgefrischt: docs/features/F-1-auswertung.md"
if grep -qF "Das Feature wertet die Messwerte aus." "$FDOC"; then ok; else bad "Überblick ging beim Auffrischen verloren"; fi
if grep -qF "2 dokumentiert" "$FDOC"; then ok; else bad "zweite Vorhaben-Doku fehlt in der Feature-Doku"; fi
# der Backlog-Spiegel nennt die Feature-Doku (RF-95)
if grep -qF "**F-1 · Auswertung** (0 offen) · Doku: docs/features/F-1-auswertung.md" "$PROJ/wetterstation/.relaybox/backlog.md"; then ok
else bad "Backlog-Spiegel ohne Feature-Doku: $(grep -F 'F-1' "$PROJ/wetterstation/.relaybox/backlog.md")"; fi

step "Feature-Doku von Hand geändert: bleibt"
printf 'Von Hand ergänzt.\n' >> "$FDOC"
cp "$FDOC" "$WORK/feature-hand.md"
rbin wetterstation doku auffrischen
expect_exit 0
expect_out "Die Feature-Doku F-1 wurde von Hand geändert – sie bleibt, wie sie ist (neu: rb doku F-1 --neu)."
expect_same_file "$WORK/feature-hand.md" "$FDOC"
rbin wetterstation doku F-1
expect_exit 1
expect_out "Die Doku zu F-1 wurde von Hand geändert (docs/features/F-1-auswertung.md). Neu schreiben lassen?"
expect_nothing_ran
expect_same_file "$WORK/feature-hand.md" "$FDOC"
KI_ATTRAPPE_AUSGABE=$(feature_answer) rbin wetterstation doku F-1 --neu
expect_exit 0
expect_ran claude
if grep -q 'Von Hand ergänzt' "$FDOC"; then bad "die Änderung von Hand ist noch da"; else ok; fi

step "rb doku zeigen F-1"
rbin wetterstation doku zeigen F-1
expect_exit 0
expect_out "# F-1 · Auswertung"
expect_not_out "relaybox-doku: feature="

echo
if [ "$FAIL" = 0 ]; then
  echo "✓ rb doku: $PASS Prüfungen bestanden."
  exit 0
fi
echo "✗ $FAIL von $((PASS + FAIL)) Prüfungen fehlgeschlagen."
exit 1
