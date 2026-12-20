#!/usr/bin/env bash
# Central CLI message resources.  Each placeholder is rendered with {{NAME}}.

ALIGN_PREFILLED_ANSWERS='Warning: {{N}} pre-filled alignment answer item(s) cleared. The user chooses the answers.'

cli_message_lookup() { # <message-key>
  case "$1" in
    ALIGN_PREFILLED_ANSWERS) printf '%s' "$ALIGN_PREFILLED_ANSWERS" ;;
    *) return 1 ;;
  esac
}

cli_render_message() { # <message-key> [name=value ...]
  local key="$1"
  shift
  local text
  local name value

  text="$(cli_message_lookup "$key")" || return 1
  for name_value in "$@"; do
    name="${name_value%%=*}"
    value="${name_value#*=}"
    text="${text//\{\{$name\}\}/$value}"
  done
  printf '%s\n' "$text"
}

cli_message_render() { # <message-key> <N>
  local value="$2"
  case "$value" in
    N=*) value="${value#N=}" ;;
  esac
  cli_render_message "$1" "N=$value"
}

cli_message() { # compatibility lookup/render alias
  cli_message_render "$@"
}
