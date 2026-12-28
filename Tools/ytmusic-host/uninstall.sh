#!/bin/bash
# Meldet den Helfer für YouTube Music wieder ab. Löscht nichts, sondern legt beide
# Dateien in den Papierkorb.
#   ./uninstall.sh [NeoBar-Ordner] [Chrome-Ordner] [Papierkorb]
set -euo pipefail

app_dir="${1:-$HOME/Library/Application Support/NeoBar}"
chrome_dir="${2:-$HOME/Library/Application Support/Google/Chrome}"
trash="${3:-$HOME/.Trash}"
name="io.github.johannesjk.neobar.ytmusic"
stamp="$(date +%Y%m%d-%H%M%S)-$$"

mkdir -p "$trash"
for file in "$chrome_dir/NativeMessagingHosts/$name.json" "$app_dir/neobar-ytmusic-host"; do
  if [[ -e "$file" || -L "$file" ]]; then
    mv "$file" "$trash/$(basename "$file")-$stamp"
    echo "In den Papierkorb gelegt: $file"
  else
    echo "Nicht vorhanden: $file"
  fi
done
echo "Die Erweiterung entfernst du in Chrome unter chrome://extensions mit \"Entfernen\"."
