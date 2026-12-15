#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
echo "Baue Relaybox CLI (rb) …"
cd "$ROOT"
swift build -c release

mkdir -p "$HOME/.local/bin"
cp -f "$ROOT/.build/release/rb" "$HOME/.local/bin/rb"
chmod +x "$HOME/.local/bin/rb"

echo "✓ rb installiert unter $HOME/.local/bin/rb"
echo "  Einrichten: rb pool setzen ~/kDrive/Relaybox-Pool"
echo "  Starten:    rb"
