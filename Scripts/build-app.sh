#!/bin/zsh
# Builds build/NeoBar.app. macOS ties privacy permissions to the signature: with a code signing certificate
# named "NeoBar" in the keychain they outlast a rebuild, without one the app is signed ad hoc and
# they have to be granted again. NEOBAR_IDENTITY names another certificate.
set -euo pipefail
cd "${0:A:h}/.."
swift build -c release --product NeoBar "$@"
bin="$(swift build -c release --show-bin-path "$@")/NeoBar"
app=build/NeoBar.app
mkdir -p "$app/Contents/MacOS"
cp "$bin" "$app/Contents/MacOS/NeoBar"
cp Resources/Info.plist "$app/Contents/Info.plist"
identity="${NEOBAR_IDENTITY:-NeoBar}"
security find-identity -p codesigning | grep -F "\"$identity\"" >/dev/null || identity=-
# The hardened runtime keeps other programs from loading their code into NeoBar and using its permissions.
codesign --force --sign "$identity" --options runtime --entitlements Resources/NeoBar.entitlements --timestamp=none "$app"
echo "$PWD/$app"
