#!/bin/zsh
# Shows or hides the Siri button in the small Control Strip.
# Usage: siri-button.sh hide|show
set -euo pipefail
domain=com.apple.controlstrip key=MiniCustomized siri=com.apple.system.siri
[[ "${1:-}" == (hide|show) ]] || { echo "usage: $0 hide|show" >&2; exit 2; }
plist="$(mktemp)"; trap 'rm -f "$plist"' EXIT
defaults export $domain "$plist"
items=(${(f)"$(plutil -extract $key json -o - "$plist" 2>/dev/null | python3 -c 'import json,sys; print("\n".join(json.load(sys.stdin)))')"}) || true
(( ${#items} )) || { echo "The Control Strip has no custom layout; change it in System Settings > Keyboard." >&2; exit 1; }
items=(${items:#$siri})
# Apple's default place for Siri is the last one.
[[ $1 == show ]] && items+=($siri)
defaults write $domain $key -array "${items[@]}"
# The Control Strip reads its layout only at launch; macOS starts it again by itself.
killall ControlStrip
