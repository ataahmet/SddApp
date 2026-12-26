#!/usr/bin/env bash
# driver-claude.sh — Claude Code CLI driver for scripts/sdd
# See specs/refactors/002-copilot-cli-agent-support/spec.md
#
# Exposes two entry points that scripts/sdd's run_agent seam dispatches to:
#   driver_claude_available          → 0 if the `claude` binary is on PATH
#   driver_claude_run_agent <agent> <mode> <model> <prompt>
#                                     → invokes `claude -p ...` for the given mode
#
# This file is sourced by scripts/sdd; it relies on $ROOT being set by the caller.

# Binary-presence check only (D6) — no auth/quota probing, no runtime fallback.
driver_claude_available() {
  command -v claude >/dev/null 2>&1
}

# Usage: driver_claude_run_agent <agent> <mode> <model> <prompt>
#   <agent> is unused by this driver (Claude dispatch happens by naming the
#   subagent inside <prompt>) but is threaded through so a future driver
#   (e.g. Copilot CLI's `--agent`) can use it without changing call sites.
#   <mode>: edit      → --permission-mode acceptEdits
#             (when RUN_AGENT_CAPTURE=1, also tees combined stdout/stderr into
#              $RUN_AGENT_OUTPUT so the caller can keep the agent's report,
#              e.g. the sdd-refine report in the critique loop)
#             The exit status is swallowed, captured or not, unless
#             RUN_AGENT_STRICT=1 (set by cmd_align), which returns the CLI's.
#           full      → --permission-mode bypassPermissions
#             (when RUN_AGENT_JSON=1, adds --output-format json, keeps the result
#              in the file $RUN_AGENT_RESULT for the caller, which removes it,
#              and prints only the report; used by 'sdd implement' to see
#              permissions.deny refusals)
#           readonly → --permission-mode dontAsk --allowedTools "Task,Read,Grep,Glob"
#             (also tees combined stdout/stderr into $RUN_AGENT_OUTPUT for
#              verdict parsing by the caller, e.g. cmd_verify)
#   Every invocation passes --settings "$SDD_CLAUDE_SETTINGS" (sddapp/claude-settings.json,
#   written by `sdd setup-user` from sddapp/deny-list.txt): the project's deny
#   rules, kept in the project but outside every file Claude Code reads on its own.
#   Every invocation reads stdin from /dev/null. `claude -p` appends whatever
#   arrives on stdin to the prompt, so without it a caller looping over a
#   here-string (cmd_implement's task list) had its remaining lines swallowed
#   by the first agent, which then ran those tasks too and ended the loop.
driver_claude_run_agent() {
  local agent="$1" mode="$2" model="$3" prompt="$4"
  case "$mode" in
    edit)
      local rc=0
      # Strict: the subshell traps INT/TERM so it outlives the CLI and passes on
      # its exit status.
      if [ "${RUN_AGENT_CAPTURE:-0}" = "1" ]; then
        RUN_AGENT_OUTPUT="$(mktemp)"
        ( [ "${RUN_AGENT_STRICT:-0}" != "1" ] || trap : INT TERM
          cd "$ROOT" && claude -p "$prompt" \
          --model "$model" \
          --settings "$SDD_CLAUDE_SETTINGS" \
          --permission-mode acceptEdits < /dev/null ) 2>&1 | tee "$RUN_AGENT_OUTPUT" || rc=$?
      else
        ( [ "${RUN_AGENT_STRICT:-0}" != "1" ] || trap : INT TERM
          cd "$ROOT" && claude -p "$prompt" \
          --model "$model" \
          --settings "$SDD_CLAUDE_SETTINGS" \
          --permission-mode acceptEdits < /dev/null ) || rc=$?
      fi
      [ "${RUN_AGENT_STRICT:-0}" != "1" ] || return "$rc"
      ;;
    full)
      if [ "${RUN_AGENT_JSON:-0}" = "1" ]; then
        RUN_AGENT_RESULT="$(mktemp)"
        ( cd "$ROOT" && claude -p "$prompt" \
          --model "$model" \
          --settings "$SDD_CLAUDE_SETTINGS" \
          --permission-mode bypassPermissions \
          --output-format json < /dev/null ) > "$RUN_AGENT_RESULT" || true
        # The report, as plain text output would show it; anything else as is.
        jq -r '(if type == "array" then map(select(.type? == "result")) | last else . end)
          | .result // empty' "$RUN_AGENT_RESULT" 2>/dev/null || cat "$RUN_AGENT_RESULT"
      else
        ( cd "$ROOT" && claude -p "$prompt" \
          --model "$model" \
          --settings "$SDD_CLAUDE_SETTINGS" \
          --permission-mode bypassPermissions < /dev/null ) || true
      fi
      ;;
    readonly)
      RUN_AGENT_OUTPUT="$(mktemp)"
      # Deliberately no `|| true` here (unlike edit/full): cmd_verify (D5) needs
      # to tell an infrastructure failure (CLI died before producing output)
      # apart from a completed run with an unparseable verdict, so this branch's
      # return value must be the real exit status of the `claude` invocation.
      # `set -o pipefail` (scripts/sdd, sourced into) makes the pipeline's status
      # the `claude` process's status even though `tee` runs after it.
      ( cd "$ROOT" && claude -p "$prompt" \
        --model "$model" \
        --settings "$SDD_CLAUDE_SETTINGS" \
        --permission-mode dontAsk \
        --allowedTools "Task,Read,Grep,Glob" < /dev/null ) 2>&1 | tee "$RUN_AGENT_OUTPUT"
      ;;
    *)
      echo "driver-claude: unknown mode '$mode'" >&2
      return 1
      ;;
  esac
}
