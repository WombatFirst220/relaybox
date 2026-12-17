#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$HOME/.local/bin"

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

mkdir -p "$BIN"
cp -f "$ROOT/.build/release/rb" "$BIN/rb"
chmod +x "$BIN/rb"

# Datei, die die Login-Shell beim Start eines neuen Terminals liest (fish: eigener Befehl, keine Datei).
case "${SHELL:-}" in
  */zsh | zsh) RC="~/.zshrc" ;;
  */bash | bash) RC="~/.bashrc" ;;
  */fish | fish) RC="" ;;
  *) RC="~/.profile" ;;
esac

echo "✓ rb installiert unter $BIN/rb"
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
