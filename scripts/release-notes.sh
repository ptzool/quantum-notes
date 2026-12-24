#!/usr/bin/env bash
# Prints Markdown release notes for TAG (default: the latest v* tag): the changes since the
# previous v* tag grouped by Conventional Commit type, plus install and verification steps.
set -euo pipefail

cd "$(dirname "$0")/.."
TAG="${1:-$(git describe --tags --match 'v[0-9]*' --abbrev=0)}"
VERSION="${TAG#v}"
REPO="${GITHUB_REPOSITORY:-ptzool/quantum-notes}"
PREVIOUS="$(git describe --tags --match 'v[0-9]*' --abbrev=0 "${TAG}^" 2>/dev/null || true)"
RANGE="${PREVIOUS:+${PREVIOUS}..}${TAG}"

section() {
  local title="$1" pattern="$2" lines
  lines="$(git log --no-merges --format='%s' "$RANGE" | grep -E "$pattern" | sed -E 's/^[a-z]+(\([^)]*\))?!?: /- /' || true)"
  [[ -n "$lines" ]] && printf '### %s\n\n%s\n\n' "$title" "$lines"
  return 0
}

echo "## Quantum Notes ${VERSION}"
echo
section "Features" '^feat(\(|:|!)'
section "Fixes" '^fix(\(|:|!)'
section "Performance" '^perf(\(|:|!)'
section "Security" '^(sec|security)(\(|:|!)'
section "Documentation" '^docs(\(|:|!)'
section "Build and CI" '^(ci|build)(\(|:|!)'
OTHER="$(git log --no-merges --format='%s' "$RANGE" | grep -vE '^(feat|fix|perf|sec|security|docs|ci|build)(\(|:|!)' | sed 's/^/- /' || true)"
[[ -n "$OTHER" ]] && printf '### Other\n\n%s\n\n' "$OTHER"

cat <<MD
### Install

1. Download \`QuantumNotes-${VERSION}.dmg\` and drag **QuantumNotes** to **Applications**.
2. Requires macOS 26 or later on Apple silicon.
3. Unless this release says it is notarized, macOS will block the first launch: open
   System Settings › Privacy & Security and click **Open Anyway** (or right-click the app › Open).

The command-line tool is in \`qn-${VERSION}-macos-arm64.zip\` (keep the \`Localization\` folder next to \`qn\`).

### Verify

\`\`\`sh
shasum -a 256 -c SHA256SUMS.txt
gh attestation verify QuantumNotes-${VERSION}.dmg --repo ${REPO}
\`\`\`

The attestation proves the files were built by this repository's release workflow from tag \`${TAG}\`.
MD
if [[ -n "$PREVIOUS" ]]; then
  echo
  echo "**Full changelog:** https://github.com/${REPO}/compare/${PREVIOUS}...${TAG}"
fi
