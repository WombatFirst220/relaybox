#!/bin/bash
# Baut eine Fassung der Mac-App zum Veröffentlichen: testet, baut im Release-Modus, signiert App und eingebettetes `rb`
# (Hardened Runtime), notarisiert und packt build/Relaybox-<Fassung>.zip. Ablauf und Voraussetzungen: docs/release.md.
#
# Nutzung: RELAYBOX_SIGN_IDENTITY=<Identität> RELAYBOX_NOTARY_PROFILE=<Profil> scripts/release-mac.sh [--ohne-notar]
#   RELAYBOX_SIGN_IDENTITY  Name der Developer-ID-Identität aus dem Schlüsselbund. „-“ signiert nur ad hoc
#                           (zum Probieren, ohne Zeitstempel; so eine App startet nur auf diesem Mac).
#   RELAYBOX_NOTARY_PROFILE Name eines mit `xcrun notarytool store-credentials <Profil>` angelegten Profils
#                           (nicht nötig mit --ohne-notar).
#   --ohne-notar            nicht notarisieren (zum Probieren)
#
# Persönliche Werte (Identität, Team, Profil) kommen nur aus der Umgebung – nie in dieses Skript schreiben.
# Das Skript veröffentlicht nichts: Tag und Release legt danach der Eigentümer selbst an (die Befehle stehen am Ende).
# Nur starten, wenn jemand am Mac sitzt – der Schlüsselbund fragt beim Signieren nach.
set -euo pipefail

notarize=1
for arg in "$@"; do
    case "$arg" in
        --ohne-notar) notarize=0 ;;
        -h|--help) sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "✗ Unbekannte Angabe: $arg (erlaubt: --ohne-notar, --help)" >&2; exit 2 ;;
    esac
done

cd "$(dirname "$0")/.."
root="$(pwd)"

fail() { echo "✗ $*" >&2; exit 1; }
step() { echo "→ $*"; }

# 1. Fassung an beiden Stellen gleich?
version="$(sed -n 's/^[[:space:]]*MARKETING_VERSION:[[:space:]]*"\([^"]*\)".*/\1/p' App/project.yml | head -n 1)"
core="$(sed -n 's/.*static let current = "\([^"]*\)".*/\1/p' Sources/RelayboxCore/Version.swift | head -n 1)"
[ -n "$version" ] || fail "MARKETING_VERSION fehlt in App/project.yml."
[ -n "$core" ] || fail "RelayboxVersion.current fehlt in Sources/RelayboxCore/Version.swift."
[ "$version" = "$core" ] || fail "Versionsnummern stimmen nicht überein: App/project.yml sagt $version, Sources/RelayboxCore/Version.swift sagt $core."
step "Fassung $version"

# 2. Vorbedingungen
[ -z "$(git status --porcelain)" ] || fail "Die Arbeitskopie hat geänderte Dateien – erst committen oder verwerfen."
if git rev-parse -q --verify "refs/tags/v$version" >/dev/null; then
    fail "Den Tag v$version gibt es schon – erst die Fassung an beiden Stellen anheben."
fi
[ -n "${RELAYBOX_SIGN_IDENTITY:-}" ] || fail "RELAYBOX_SIGN_IDENTITY fehlt – Name der Developer-ID-Identität aus dem Schlüsselbund."
if [ "$notarize" = 1 ] && [ -z "${RELAYBOX_NOTARY_PROFILE:-}" ]; then
    fail "RELAYBOX_NOTARY_PROFILE fehlt – Name des Profils aus \`xcrun notarytool store-credentials\` (oder --ohne-notar)."
fi
command -v xcodegen >/dev/null 2>&1 || fail "XcodeGen fehlt (brew install xcodegen)."
step "Arbeitskopie sauber, Tag v$version noch frei"

# 3. Tests
mkdir -p "$root/build"
step "swift test …"
swift test >"$root/build/release-swift-test.log" 2>&1 || { tail -n 30 "$root/build/release-swift-test.log" >&2; fail "swift test ist nicht grün (Protokoll: build/release-swift-test.log)."; }

# 4. Release-Build (unsigniert; signiert wird danach von innen nach außen)
step "Release-Build der App …"
rm -rf "$root/build/release"
(
    cd App
    xcodegen generate >/dev/null
    xcodebuild -project Relaybox.xcodeproj -scheme Relaybox -configuration Release \
        -derivedDataPath ../build/release CODE_SIGNING_ALLOWED=NO build >"$root/build/release-xcodebuild.log" 2>&1
) || { tail -n 30 "$root/build/release-xcodebuild.log" >&2; fail "Der Release-Build ist gescheitert (Protokoll: build/release-xcodebuild.log)."; }
app="$root/build/release/Build/Products/Release/Relaybox.app"
[ -x "$app/Contents/MacOS/rb" ] || fail "rb liegt nicht im App-Bundle ($app/Contents/MacOS/rb)."

# 5. Signieren: erst das eingebettete rb, dann die App
step "Signieren …"
sign=(codesign --force --options runtime --sign "$RELAYBOX_SIGN_IDENTITY")
[ "$RELAYBOX_SIGN_IDENTITY" = "-" ] || sign+=(--timestamp)
# --identifier: ohne Info.plist nähme codesign sonst den Namen der Linker-Signatur (rb-<Prüfsumme>)
"${sign[@]}" --identifier rb "$app/Contents/MacOS/rb"
"${sign[@]}" --entitlements App/Mac/Relaybox.entitlements "$app"
codesign --verify --deep --strict "$app" || fail "Die Signatur der App ist nicht gültig."

# 6. Packen
zip="$root/build/Relaybox-$version.zip"
pack() { rm -f "$zip"; ditto -c -k --keepParent "$app" "$zip"; }
pack
step "Gepackt: build/Relaybox-$version.zip"

# 7. Notarisieren
if [ "$notarize" = 1 ]; then
    step "Notarisieren (wartet auf Apple) …"
    xcrun notarytool submit "$zip" --keychain-profile "$RELAYBOX_NOTARY_PROFILE" --wait
    xcrun stapler staple "$app"
    pack
    spctl -a -vv "$app"
    step "Notarisiert, Ticket angeheftet, neu gepackt"
else
    step "Nicht notarisiert (--ohne-notar)"
fi

# 8. Abschluss – veröffentlichen macht der Eigentümer selbst
echo "✓ Fertig: $zip"
echo "Jetzt selbst ausführen, beide direkt nacheinander (rb update sieht den Tag sofort):"
echo "git tag v$version && git push origin v$version"
echo "gh release create v$version build/Relaybox-$version.zip --title \"Relaybox $version\" --notes-file <Änderungen>"
