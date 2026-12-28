#!/bin/bash
# Installiert das Claude-Code-Add-on "touchbar-usage", das die gemeldete Auslastung
# für die Touch Bar in ~/.claude/touchbar-status/usage.json ablegt.
# Legt nur den Ordner ~/.claude/skills/touchbar-usage an. settings.json, Statusleiste
# und alle anderen Einträge bleiben unberührt.
#   ./install.sh [Claude-Ordner]      Standard: ~/.claude
set -euo pipefail

source_dir="$(cd "$(dirname "$0")" && pwd)/touchbar-usage"
claude_dir="${1:-$HOME/.claude}"
target="$claude_dir/skills/touchbar-usage"
files=(.claude-plugin/plugin.json hooks/hooks.json hooks/register.ts)

[[ -d "$claude_dir" ]] || { echo "Ordner fehlt: $claude_dir" >&2; exit 1; }

if [[ -e "$target" || -L "$target" ]]; then
  if [[ -L "$target" ]] || ! grep -q '"name": "touchbar-usage"' "$target/.claude-plugin/plugin.json" 2>/dev/null; then
    echo "Dort liegt schon etwas anderes, nichts geändert: $target" >&2; exit 1
  fi
  same=1
  for file in "${files[@]}"; do cmp -s "$source_dir/$file" "$target/$file" || same=0; done
  if (( same )); then echo "Schon installiert: $target"; exit 0; fi
  # Außerhalb von skills/, sonst würde Claude Code auch die Sicherung laden.
  backup="$claude_dir/touchbar-status/backup-$(date +%Y%m%d-%H%M%S)-$$"
  mkdir -p "$(dirname "$backup")"
  mv "$target" "$backup"
  echo "Bisherige Version gesichert: $backup"
fi

for file in "${files[@]}"; do
  mkdir -p "$(dirname "$target/$file")"
  cp "$source_dir/$file" "$target/$file"
done
echo "Installiert: $target"
echo "Gilt für neu gestartete Claude-Sitzungen, in laufenden nach /reload-plugins."
