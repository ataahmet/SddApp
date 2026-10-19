#!/usr/bin/env bash
set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
TAG="${1:-v0.4.0}"
BASELINE_DIR="$SCRIPT_DIR/fixtures/regression-v0.4.0"
WORKTREE="$(mktemp -d "${TMPDIR:-/tmp}/sdd-v040-worktree.XXXXXX")"
OUTPUT_PARENT="$(mktemp -d "${TMPDIR:-/tmp}/sdd-v040-baseline.XXXXXX")"
OUTPUT="$OUTPUT_PARENT/captured"

cleanup() {
  git -C "$REPO_ROOT" worktree remove --force "$WORKTREE" >/dev/null 2>&1 || true
  rm -rf "$WORKTREE" "$OUTPUT_PARENT"
}
trap cleanup EXIT HUP INT TERM

if ! git -C "$REPO_ROOT" rev-parse --verify "$TAG^{commit}" >/dev/null 2>&1; then
  echo "Baseline tag not found: $TAG" >&2
  exit 1
fi

if [ "$TAG" != "v0.4.0" ]; then
  echo "The committed fixture path is specific to v0.4.0; refusing tag '$TAG'." >&2
  exit 1
fi
if [ -e "$BASELINE_DIR" ]; then
  echo "Baseline already exists: $BASELINE_DIR" >&2
  exit 1
fi

git -C "$REPO_ROOT" worktree add --detach "$WORKTREE" "$TAG" >/dev/null
bash "$SCRIPT_DIR/rules-test.sh" --record-baseline "$WORKTREE" "$OUTPUT"
mkdir -p "$BASELINE_DIR"
cp -R "$OUTPUT/." "$BASELINE_DIR/"
echo "Created regression baseline from $TAG at scripts/test/fixtures/regression-v0.4.0."
