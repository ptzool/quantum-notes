#!/usr/bin/env bash
# CI helper: imports the Developer ID certificate from MACOS_CERTIFICATE_P12_BASE64 into a
# temporary keychain that only codesign may use. The release workflow deletes it afterwards.
set -euo pipefail

: "${MACOS_CERTIFICATE_P12_BASE64:?}" "${MACOS_CERTIFICATE_PASSWORD:?}" "${MACOS_SIGN_IDENTITY:?}" "${RUNNER_TEMP:?}"
KEYCHAIN="$RUNNER_TEMP/signing.keychain-db"
KEYCHAIN_PASSWORD="$(openssl rand -base64 32)"
P12="$RUNNER_TEMP/certificate.p12"
trap 'rm -f "$P12"' EXIT

printf '%s' "$MACOS_CERTIFICATE_P12_BASE64" | base64 --decode > "$P12"
chmod 600 "$P12"
security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security set-keychain-settings -lut 3600 "$KEYCHAIN"
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security import "$P12" -k "$KEYCHAIN" -P "$MACOS_CERTIFICATE_PASSWORD" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN" >/dev/null
security list-keychains -d user -s "$KEYCHAIN" $(security list-keychains -d user | tr -d '"')
security find-identity -v -p codesigning "$KEYCHAIN" | grep -q "$MACOS_SIGN_IDENTITY" || {
  echo "::error::Signing identity not found in the imported certificate"
  exit 1
}
