#!/usr/bin/env bash
# Builds build/QuantumNotes.app and build/qn from the Swift package (no Xcode project needed).
#
# Version: VERSION (e.g. 1.2.0 or 1.2.0-beta.1) and BUILD_NUMBER (integer). Without them the
# version comes from the latest v* git tag and the build number from the commit count, and
# local builds are marked "-dev" when HEAD is not exactly on a tag.
#
# Signing: SIGN_IDENTITY (default "-", ad-hoc). A Developer ID / Apple Development identity
# enables the biometric Keychain access control and is required for notarization.
set -euo pipefail

cd "$(dirname "$0")/.."
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
APP="build/QuantumNotes.app"

if [[ -z "${VERSION:-}" ]]; then
  LATEST_TAG="$(git describe --tags --match 'v[0-9]*' --abbrev=0 2>/dev/null || echo v0.0.0)"
  VERSION="${LATEST_TAG#v}"
  if ! git describe --tags --exact-match --match 'v[0-9]*' >/dev/null 2>&1; then
    VERSION="${VERSION}-dev+$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
  fi
fi
BUILD_NUMBER="${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"

# Semantic version: MAJOR.MINOR.PATCH with optional -prerelease and +build parts.
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?$ ]]; then
  echo "Invalid VERSION: $VERSION (expected e.g. 1.2.3 or 1.2.3-beta.1)" >&2
  exit 1
fi
if [[ ! "$BUILD_NUMBER" =~ ^[0-9]+$ ]]; then
  echo "Invalid BUILD_NUMBER: $BUILD_NUMBER" >&2
  exit 1
fi
SHORT_VERSION="${VERSION%%[-+]*}"   # CFBundleShortVersionString must be numeric

mkdir -p build
PLIST="build/Info.plist"
cat > "$PLIST" <<PLIST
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
  <key>CFBundleShortVersionString</key><string>${SHORT_VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
  <key>QNVersion</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHumanReadableCopyright</key><string>Quantum Notes contributors</string>
  <key>NSSupportsAutomaticTermination</key><false/>
  <key>NSSupportsSuddenTermination</key><false/>
</dict>
</plist>
PLIST
plutil -lint "$PLIST" >/dev/null

# The same Info.plist is embedded into the executables, so `qn --version` can report it.
LINK_PLIST=(-Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$PWD/$PLIST")
swift build -c release "${LINK_PLIST[@]}"
BIN_DIR="$(swift build -c release --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/QuantumNotes" "$APP/Contents/MacOS/QuantumNotes"
cp "$PLIST" "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Translations (hu, en, de): inside the app bundle, and next to qn for the command-line tool.
cp -R Resources/Localization/*.lproj "$APP/Contents/Resources/"
cp "$BIN_DIR/qn" build/qn
rm -rf build/Localization
cp -R Resources/Localization build/Localization

# Real identities get a secure timestamp, which notarization requires; ad-hoc signatures cannot.
TIMESTAMP="--timestamp=none"
[[ "$SIGN_IDENTITY" != "-" ]] && TIMESTAMP="--timestamp"
for target in "$APP" build/qn; do
  codesign --force --options runtime "$TIMESTAMP" --sign "$SIGN_IDENTITY" "$target"
done
codesign --verify --strict "$APP"
codesign --verify --strict build/qn
echo "Built $APP and build/qn, version $VERSION ($BUILD_NUMBER), signing identity: $SIGN_IDENTITY"
