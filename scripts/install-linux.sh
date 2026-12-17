#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$HOME/.local/bin"

# --dienst: zusätzlich den Relaybox-Dienst (rb-dienst) bauen – das freiwillige Programm für einen Server (docs/dienst.md).
DIENST=0
for arg in "$@"; do
  case "$arg" in
    --dienst) DIENST=1 ;;
    -h | --help)
      echo "Aufruf: scripts/install-linux.sh [--dienst]"
      echo "  Baut rb und kopiert es nach ~/.local/bin. Mit --dienst zusätzlich rb-dienst (Relaybox-Dienst)."
      exit 0
      ;;
    *)
      echo "✗ Unbekannte Angabe: $arg (möglich: --dienst)" >&2
      exit 2
      ;;
  esac
done

if ! command -v swift >/dev/null 2>&1; then
  echo "✗ Swift fehlt. Relaybox braucht die Swift-6-Toolchain: https://www.swift.org/install/linux/ – danach dieses Skript nochmal starten." >&2
  exit 1
fi

echo "Baue Relaybox CLI (rb) …"
cd "$ROOT"
# Swift-Laufzeit und Foundation fest einbauen: rb läuft dann weiter, auch wenn die Toolchain
# später aktualisiert oder entfernt wird. Nur das Programm rb bauen – das Paket enthält auch
# rbtestkind, ein reines Hilfsprogramm für die Tests, das nicht ausgeliefert wird.
swift build -c release --static-swift-stdlib --product rb
if [ "$DIENST" = 1 ]; then
  echo "Baue Relaybox-Dienst (rb-dienst) …"
  swift build -c release --static-swift-stdlib --product rb-dienst
fi

mkdir -p "$BIN"
cp -f "$ROOT/.build/release/rb" "$BIN/rb"
chmod +x "$BIN/rb"
if [ "$DIENST" = 1 ]; then
  cp -f "$ROOT/.build/release/rb-dienst" "$BIN/rb-dienst"
  chmod +x "$BIN/rb-dienst"
fi

# Datei, die die Login-Shell beim Start eines neuen Terminals liest (fish: eigener Befehl, keine Datei).
case "${SHELL:-}" in
  */zsh | zsh) RC="~/.zshrc" ;;
  */bash | bash) RC="~/.bashrc" ;;
  */fish | fish) RC="" ;;
  *) RC="~/.profile" ;;
esac

echo "✓ rb installiert unter $BIN/rb"
if [ "$DIENST" = 1 ]; then
  echo "✓ rb-dienst installiert unter $BIN/rb-dienst"
  echo "  Einrichten: rb-dienst einrichten   (danach rb-dienst anmelden … und rb-dienst pruefen)"
fi
case ":$PATH:" in
  *":$BIN:"* | *":$BIN/:"*)
    echo "  Einrichten: rb pool   (zeigt erkannte Sync-Ordner und den passenden Befehl)"
    echo "  Starten:    rb"
    ;;
  *)
    echo
    echo "! $BIN ist noch nicht im Suchpfad (PATH) – \`rb\` wird so nicht gefunden."
    if [ -z "$RC" ]; then
      echo "  In fish einmalig ausführen (gilt sofort und für jedes neue Terminal):"
      echo "    fish_add_path ~/.local/bin"
    else
      echo "  Einmalig eintragen (gilt für jedes neue Terminal):"
      echo "    echo 'export PATH=\"\$HOME/.local/bin:\$PATH\"' >> $RC"
      echo "  Für dieses Terminal sofort:"
      echo "    export PATH=\"\$HOME/.local/bin:\$PATH\""
    fi
    echo "  Einrichten: rb pool   (zeigt erkannte Sync-Ordner und den passenden Befehl)"
    ;;
esac

if ! command -v git >/dev/null 2>&1; then
  echo
  echo "! git fehlt – rb braucht es zum Arbeiten. Bitte über die Paketverwaltung installieren."
fi
echo '  Aktualisieren: im Klon `git pull` und dieses Skript erneut starten.'
