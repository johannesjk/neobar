#!/bin/bash
# Entfernt "touchbar-usage" wieder. Löscht nichts, sondern legt den Ordner in den Papierkorb.
#   ./uninstall.sh [Claude-Ordner] [Papierkorb]      Standard: ~/.claude ~/.Trash
set -euo pipefail

claude_dir="${1:-$HOME/.claude}"
trash="${2:-$HOME/.Trash}"
target="$claude_dir/skills/touchbar-usage"

if [[ ! -e "$target" ]]; then echo "Nicht installiert: $target"; exit 0; fi
if [[ -L "$target" ]] || ! grep -q '"name": "touchbar-usage"' "$target/.claude-plugin/plugin.json" 2>/dev/null; then
  echo "Das ist nicht dieses Add-on, nichts geändert: $target" >&2; exit 1
fi
mkdir -p "$trash"
moved="$trash/touchbar-usage-$(date +%Y%m%d-%H%M%S)-$$"
mv "$target" "$moved"
echo "In den Papierkorb gelegt: $moved"
echo "Die letzten Zahlen bleiben in $claude_dir/touchbar-status."
