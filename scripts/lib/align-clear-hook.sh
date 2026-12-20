#!/usr/bin/env bash
# align-clear-hook.sh - cleanup-only hook for align Edit/Write tool calls.

payload="$(cat 2>/dev/null)" || payload=""

project_root="${CLAUDE_PROJECT_DIR:-$PWD}"
path=""
copilot_payload=0

if [ -n "$payload" ] && command -v jq >/dev/null 2>&1; then
  claude_path="$(printf '%s' "$payload" | jq -r '.tool_input.file_path // empty' 2>/dev/null)" || claude_path=""
  if [ -n "$claude_path" ]; then
    path="$claude_path"
  else
    copilot_payload=1
    copilot_value="$(printf '%s' "$payload" | jq -r '.toolArgs.filePath // .toolArgs.file_path // empty' 2>/dev/null)" || copilot_value=""
    path="$copilot_value"
  fi
else
  if [ -n "$payload" ]; then
    payload_key="$(printf '%s' "$payload" | sed -n 's/.*"tool_input"[[:space:]]*:[[:space:]]*{.*/tool_input/p' 2>/dev/null)"
    if [ -n "$payload_key" ]; then
      path="$(printf '%s' "$payload" | sed -n 's/.*"file_path"[[:space:]]*:[[:space:]]*"\\([^"]*spec\\.md\\)".*/\1/p' 2>/dev/null | head -n 1)"
    else
      path="$(printf '%s' "$payload" | sed -n 's/.*"toolArgs"[[:space:]]*:[[:space:]]*".*\\([^"]*spec\\.md\\)".*/\1/p' 2>/dev/null | head -n 1)"
      [ -n "$path" ] && copilot_payload=1
      if [ -z "$path" ]; then
        path="$(printf '%s' "$payload" | sed -n 's/.*"filePath"[[:space:]]*:[[:space:]]*"\\([^"]*spec\\.md\\)".*/\1/p' 2>/dev/null | head -n 1)"
        [ -n "$path" ] && copilot_payload=1
      fi
      if [ -z "$path" ]; then
        path="$(printf '%s' "$payload" | sed -n 's/.*[[:space:]]"\\([^"]*spec\\.md\\)".*/\1/p' 2>/dev/null | head -n 1)"
        [ -n "$path" ] && copilot_payload=1
      fi
    fi
  fi
fi

[ -n "$path" ] || exit 0

case "$path" in
  /*) ;;
  *) path="$project_root/$path" ;;
esac

case "$path" in
  */specs/*/spec.md) ;;
  *) exit 0 ;;
esac

if [ -n "${SDD_ALIGN_SPEC:-}" ]; then
  align_spec="$SDD_ALIGN_SPEC"
  case "$align_spec" in
    /*) ;;
    *) align_spec="$project_root/$align_spec" ;;
  esac
  [ "$path" = "$align_spec" ] || exit 0
elif [ "$copilot_payload" -eq 1 ]; then
  exit 0
fi

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)" || exit 0
source "$script_dir/alignment.sh" 2>/dev/null || exit 0
alignment_clear_answers "$path" >/dev/null 2>&1 || exit 0
exit 0
