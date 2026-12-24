#!/usr/bin/env bash
# Creates an annotated release tag after checking that the tree is clean, on main, and tested.
# It does not push: pushing the tag starts the GitHub release workflow.
#
#   scripts/release.sh 0.5.0
#   scripts/release.sh 1.0.0-beta.1
set -euo pipefail

cd "$(dirname "$0")/.."
VERSION="${1:-}"
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]]; then
  echo "Usage: scripts/release.sh MAJOR.MINOR.PATCH[-prerelease]" >&2
  exit 1
fi
TAG="v$VERSION"

[[ -z "$(git status --porcelain)" ]] || { echo "Working tree is not clean." >&2; exit 1; }
BRANCH="$(git rev-parse --abbrev-ref HEAD)"
[[ "$BRANCH" == "main" ]] || { echo "Release from main (current: $BRANCH)." >&2; exit 1; }
git rev-parse -q --verify "refs/tags/$TAG" >/dev/null && { echo "Tag $TAG already exists." >&2; exit 1; }

LATEST="$(git describe --tags --match 'v[0-9]*' --abbrev=0 2>/dev/null || echo v0.0.0)"
if [[ "$(printf '%s\n%s\n' "${LATEST#v}" "$VERSION" | sort -V | tail -1)" != "$VERSION" ]]; then
  echo "Version $VERSION is not newer than $LATEST." >&2
  exit 1
fi

swift test
VERSION="$VERSION" ./scripts/build-app.sh

git tag -a "$TAG" -m "Quantum Notes $VERSION"
echo
echo "Created tag $TAG. Release notes preview:"
echo
./scripts/release-notes.sh "$TAG"
echo
echo "Publish with:  git push origin main $TAG"
