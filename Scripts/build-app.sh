#!/bin/zsh
# Builds build/NeoBar.app with an ad-hoc signature.
# macOS ties privacy permissions to the signature, so a rebuild needs them granted again.
set -euo pipefail
cd "${0:A:h}/.."
swift build -c release --product NeoBar "$@"
bin="$(swift build -c release --show-bin-path "$@")/NeoBar"
app=build/NeoBar.app
mkdir -p "$app/Contents/MacOS"
cp "$bin" "$app/Contents/MacOS/NeoBar"
cp Resources/Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
echo "$PWD/$app"
