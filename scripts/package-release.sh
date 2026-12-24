#!/usr/bin/env bash
# Packages an already built app (scripts/build-app.sh) into release assets in dist/:
#   QuantumNotes-<version>.dmg        drag-to-Applications installer
#   qn-<version>-macos-arm64.zip      command-line tool with its translations
#   SHA256SUMS.txt                    checksums of both
#
# Optional notarization (needs a Developer ID signed build and an App Store Connect API key):
#   NOTARY_KEY_PATH, NOTARY_KEY_ID, NOTARY_ISSUER_ID
set -euo pipefail

cd "$(dirname "$0")/.."
APP="build/QuantumNotes.app"
[[ -d "$APP" ]] || { echo "Missing $APP, run scripts/build-app.sh first." >&2; exit 1; }
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :QNVersion' "$APP/Contents/Info.plist")"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
DIST="dist"
DMG="$DIST/QuantumNotes-${VERSION}.dmg"
CLI_ZIP="$DIST/qn-${VERSION}-macos-arm64.zip"

rm -rf "$DIST"
mkdir -p "$DIST"
STAGING="$(mktemp -d)"
trap 'rm -rf "$STAGING"' EXIT

# Disk image: the app, a link to /Applications and a short note.
mkdir -p "$STAGING/dmg"
cp -R "$APP" "$STAGING/dmg/"
ln -s /Applications "$STAGING/dmg/Applications"
cat > "$STAGING/dmg/READ ME.txt" <<TXT
Quantum Notes ${VERSION}

Drag "QuantumNotes" onto "Applications".

If macOS says the app cannot be opened because the developer cannot be verified,
this build is not notarized: open System Settings > Privacy & Security and click
"Open Anyway", or right-click the app and choose Open.

Verify the download: shasum -a 256 -c SHA256SUMS.txt
More: https://github.com/ptzool/quantum-notes
TXT
hdiutil create -quiet -volname "Quantum Notes ${VERSION}" -srcfolder "$STAGING/dmg" \
  -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$DMG"
if [[ "$SIGN_IDENTITY" != "-" ]]; then
  codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
fi

if [[ -n "${NOTARY_KEY_PATH:-}" && -n "${NOTARY_KEY_ID:-}" && -n "${NOTARY_ISSUER_ID:-}" ]]; then
  [[ "$SIGN_IDENTITY" != "-" ]] || { echo "Notarization needs a Developer ID signed build." >&2; exit 1; }
  xcrun notarytool submit "$DMG" --key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" \
    --issuer "$NOTARY_ISSUER_ID" --wait
  xcrun stapler staple "$DMG"
fi

# Command-line tool: qn plus the Localization folder it reads next to itself.
mkdir -p "$STAGING/cli/qn-${VERSION}"
cp build/qn "$STAGING/cli/qn-${VERSION}/qn"
cp -R build/Localization "$STAGING/cli/qn-${VERSION}/Localization"
(cd "$STAGING/cli" && ditto -c -k --norsrc --noextattr --noqtn --keepParent "qn-${VERSION}" "$OLDPWD/$CLI_ZIP")

(cd "$DIST" && shasum -a 256 "$(basename "$DMG")" "$(basename "$CLI_ZIP")" > SHA256SUMS.txt)
cat "$DIST/SHA256SUMS.txt"
echo "Release assets in $DIST/"
