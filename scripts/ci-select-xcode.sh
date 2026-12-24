#!/usr/bin/env bash
# CI helper: selects the newest Xcode installed on the runner (the macOS 26 SDK is required for
# CryptoKit's ML-KEM and ML-DSA) and prints the toolchain versions.
set -euo pipefail

XCODE="$(ls -d /Applications/Xcode_*.app 2>/dev/null | sort -V | tail -1 || true)"
if [[ -n "$XCODE" ]]; then
  sudo xcode-select --switch "$XCODE/Contents/Developer"
fi
xcodebuild -version
swift --version
SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version)"
echo "macOS SDK $SDK_VERSION"
if [[ "${SDK_VERSION%%.*}" -lt 26 ]]; then
  echo "::error::macOS 26 SDK or newer is required (found $SDK_VERSION)"
  exit 1
fi
