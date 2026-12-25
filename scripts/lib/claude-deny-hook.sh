#!/usr/bin/env bash
# claude-deny-hook.sh — Claude Code PreToolUse hook for the SDD deny list.
#
# Claude Code sends each tool call to this script as JSON on stdin. When the
# call matches an entry of the list, the script prints a PreToolUse "deny"
# decision. Otherwise it prints nothing and Claude's normal permission flow
# decides. It exits 0 either way.
#
# A denial also carries "continue": false, which stops the session, and is
# appended to $SDD_DENIAL_RECORD when 'sdd implement' exports one: one JSON
# object per line, {"entry":"<deny-list entry>"}. The call stays denied even if
# that write fails.
#
# Matching:
#   - one-word entries (".env", "*.jks") are compared, as shell globs, with the
#     last path component of every path-like token in the call's arguments.
#     File contents being written and free-text descriptions are skipped.
#   - multi-word entries ("git push --force") are compared with the start of
#     the whole command string of a Bash call.
# Without jq, or when the input cannot be parsed, the raw input is scanned
# instead, and a multi-word entry matches anywhere in it: that can refuse more
# than needed.
#
# Limits: a command that reaches a file without naming it (`grep -r x .`, a
# script that opens files itself) is not seen.
#
# The list is read on every call ($SDD_DENY_LIST, default
# $PWD/sddapp/deny-list.txt).
set -f          # entries and tokens contain '*': never expand them against the disk
export LC_ALL=C # tr must not stop on bytes that are invalid in the user's locale

list="${SDD_DENY_LIST:-$PWD/sddapp/deny-list.txt}"
if [ ! -f "$list" ]; then
  echo "sdd-deny hook: $list not found, nothing is denied; run ./scripts/sdd setup-user" >&2
  exit 0
fi

record_denial() { # <entry>
  local line
  [ -n "${SDD_DENIAL_RECORD:-}" ] || return 0
  line="$(jq -cn --arg entry "$1" '{entry: $entry}' 2>/dev/null)" \
    || line="{\"entry\":\"$(printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g')\"}"
  { printf '%s\n' "$line" >> "$SDD_DENIAL_RECORD"; } 2>/dev/null \
    || echo "sdd-deny hook: cannot write the denial record $SDD_DENIAL_RECORD" >&2
}

deny() { # <entry>
  local reason
  record_denial "$1"
  # shellcheck disable=SC1003 # deletes '"' and '\' so the reason stays valid JSON
  reason="$(printf '%s' "$1" | tr -d '"\\')"
  printf '{"continue":false,"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"Blocked by the SDD deny list (%s)"}}\n' "$reason"
  exit 0
}

payload="$(cat)"
args=""      # the text scanned for file names
command=""   # the command string of a Bash call
parsed=0
# Fails on input that is not JSON or carries no tool arguments.
input='(.tool_input // .toolArgs // error("no tool arguments"))
  | if type == "string" then (try fromjson catch .) else . end'
if command -v jq >/dev/null 2>&1 \
   && args="$(printf '%s' "$payload" | jq -r "($input)"' as $a
        | ["file_text", "content", "new_content", "insert_text", "new_source",
           "old_str", "new_str", "old_string", "new_string", "description"] as $skip
        | if ($a | type) == "string" then $a
          else $a | paths(type == "string") as $p
               | select(($skip | index($p[-1] | tostring)) == null)
               | getpath($p)
          end' 2>/dev/null)" \
   && command="$(printf '%s' "$payload" | jq -r 'select(.tool_name == "Bash") | '"$input"'
        | if type == "object" then .command // empty else . end' 2>/dev/null)"; then
  parsed=1
  command="${command#"${command%%[![:space:]]*}"}"
else
  # Also scan with JSON's \n, \r and \t as spaces, or "\n.env" reads as "n.env".
  args="$payload $(printf '%s' "$payload" | sed 's/\\[nrt]/ /g')"
fi

tokens="$(printf '%s' "$args" | tr -c 'A-Za-z0-9._/*~-' ' ')"

while IFS= read -r entry || [ -n "$entry" ]; do
  entry="${entry#"${entry%%[![:space:]]*}"}"
  entry="${entry%"${entry##*[![:space:]]}"}"
  case "$entry" in
    ""|"#"*) ;;
    *" "*)
      if [ "$parsed" -eq 1 ]; then
        # As in a Bash(<command> *) rule, only '*' is a wildcard.
        pattern="${entry//\\/\\\\}"
        pattern="${pattern//\?/\\?}"
        pattern="${pattern//\[/\\[}"
        # shellcheck disable=SC2254 # the pattern is a glob on purpose
        case "$command" in
          $pattern|${pattern}[[:space:]]*) deny "$entry" ;;
        esac
      else
        case "$payload" in
          *"$entry"*) deny "$entry" ;;
        esac
      fi
      ;;
    *)
      for tok in $tokens; do
        # shellcheck disable=SC2254 # the entry is a glob on purpose
        case "${tok##*/}" in
          "") ;;
          $entry) deny "$entry" ;;
        esac
      done
      ;;
  esac
done < "$list"
exit 0
