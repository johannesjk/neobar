#!/bin/bash
# Baut den Helfer für YouTube und YouTube Music und meldet ihn bei Chrome an.
# Legt genau zwei Dateien an: den Helfer und seine Anmeldung. Die Erweiterung selbst
# muss einmal von Hand in Chrome geladen werden.
#   ./install.sh [NeoBar-Ordner] [Chrome-Ordner]
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
app_dir="${1:-$HOME/Library/Application Support/NeoBar}"
chrome_dir="${2:-$HOME/Library/Application Support/Google/Chrome}"
name="io.github.johannesjk.neobar.ytmusic"
helper="$app_dir/neobar-ytmusic-host"
manifest="$chrome_dir/NativeMessagingHosts/$name.json"
origin="$(sed -n 's/^let extensionOrigin = "\(.*\)"$/\1/p' "$here/main.swift")"

[[ -n "$origin" ]] || { echo "Kennung der Erweiterung fehlt in main.swift" >&2; exit 1; }
[[ -d "$chrome_dir" ]] || { echo "Chrome-Ordner fehlt: $chrome_dir" >&2; exit 1; }
[[ "$helper" == /* && "$helper" != *[\"\\]* ]] || { echo "Ungeeigneter Pfad: $helper" >&2; exit 1; }
if [[ -L "$manifest" || -L "$helper" ]]; then echo "Dort liegt ein Verweis, nichts geändert." >&2; exit 1; fi

build="$(mktemp -d)"
trap 'rm -rf "$build"' EXIT
swiftc -O -swift-version 5 -o "$build/helper" "$here/main.swift"
# Verhindert, dass andere Programme eigenen Code in den Helfer laden.
codesign --force --sign - --options runtime "$build/helper"

mkdir -p "$app_dir" "$(dirname "$manifest")"
# Austauschen statt überschreiben, falls gerade ein Helfer läuft.
cp "$build/helper" "$helper.new"
chmod 755 "$helper.new"
mv -f "$helper.new" "$helper"
cat > "$manifest" <<JSON
{
  "name": "$name",
  "description": "NeoBar: YouTube and YouTube Music",
  "path": "$helper",
  "type": "stdio",
  "allowed_origins": ["$origin"]
}
JSON
echo "Installiert: $helper"
echo "Angemeldet:  $manifest"
echo
echo "Jetzt einmal in Chrome:"
echo "  1. chrome://extensions öffnen und oben rechts den Entwicklermodus einschalten"
echo "  2. \"Entpackte Erweiterung laden\" und diesen Ordner wählen:"
echo "     $(cd "$here/../../Extension" && pwd)"
echo "  3. Offene YouTube-Seiten neu laden (Cmd+R)"
