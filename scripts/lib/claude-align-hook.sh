#!/usr/bin/env bash
# claude-align-hook.sh — Claude Code PostToolUse hook for 'sdd align'.
#
# Claude Code sends each finished tool call to this script as JSON on stdin.
# When the call wrote the spec under alignment ($SDD_ALIGN_SPEC, exported only
# by 'sdd align'), the script removes the selection marks, answers and
# preference tags the agent put there. The file changes on disk, so the agent
# may need to read it again before its next edit.
#
# Without jq, or when no path can be extracted, $SDD_ALIGN_SPEC is cleaned.
# It prints nothing on success. It exits 0 when out of scope or cleaned, and 1
# with one line on stderr when the cleanup fails.

dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null && pwd)"
# shellcheck source=scripts/lib/alignment.sh
. "$dir/alignment.sh" || exit 1
# shellcheck disable=SC2034 # read by alignment_hook_target
ROOT="$(cd "$dir/../.." >/dev/null && pwd)"

payload="$(cat)"
tool=""
path=""
if command -v jq >/dev/null 2>&1; then
  tool="$(printf '%s' "$payload" | jq -r '.tool_name // empty' 2>/dev/null)" || tool=""
  path="$(printf '%s' "$payload" | jq -r '.tool_input.file_path // empty' 2>/dev/null)" || path=""
fi

case "$tool" in
  ""|Write|Edit|MultiEdit) ;;
  *) exit 0 ;;
esac
alignment_hook_target "$path" || exit 0

if ! alignment_clean "$SDD_ALIGN_SPEC" >/dev/null 2>&1; then
  echo "sdd-align hook: cannot clean $SDD_ALIGN_SPEC" >&2
  exit 1
fi
exit 0
