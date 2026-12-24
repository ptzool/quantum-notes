#!/usr/bin/env bash
# Builds build/QuantumNotes.app from the Swift package (no Xcode project needed).
# Set SIGN_IDENTITY to a Developer ID / Apple Development identity to enable the
# biometric Keychain access control; the default is an ad-hoc signature.
set -euo pipefail

cd "$(dirname "$0")/.."
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
APP="build/QuantumNotes.app"

swift build -c release
BIN="$(swift build -c release --show-bin-path)/QuantumNotes"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/QuantumNotes"
cp "$(dirname "$BIN")/qn" build/qn
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Translations (hu, en, de): inside the app bundle, and next to qn for the command-line tool.
cp -R Resources/Localization/*.lproj "$APP/Contents/Resources/"
rm -rf build/Localization
cp -R Resources/Localization build/Localization

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Quantum Notes</string>
  <key>CFBundleDisplayName</key><string>Quantum Notes</string>
  <key>CFBundleIdentifier</key><string>hu.quantumnotes.app</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>hu</string><string>en</string><string>de</string></array>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleExecutable</key><string>QuantumNotes</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSSupportsAutomaticTermination</key><false/>
  <key>NSSupportsSuddenTermination</key><false/>
</dict>
</plist>
PLIST

codesign --force --options runtime --sign "$SIGN_IDENTITY" "$APP"
codesign --verify --strict "$APP"
echo "Built $APP (signing identity: $SIGN_IDENTITY)"
