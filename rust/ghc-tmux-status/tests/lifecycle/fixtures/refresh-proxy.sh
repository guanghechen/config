#!/bin/sh
printf '%s\n' "$*" >>"$GHC_TMUX_CALL_LOG"
snapshot_output=${GHC_TMUX_SNAPSHOT_OUTPUT:-${GHC_TMUX_STATUS_OFF_AFTER_SNAPSHOT:-}}
if [ -n "$snapshot_output" ]; then
  case "$*" in
    *__GHC_STATUS_CONTEXT__*)
      "$GHC_TMUX_REAL_TMUX" "$@" >"$snapshot_output"
      result=$?
      if [ -n "${GHC_TMUX_STATUS_OFF_AFTER_SNAPSHOT:-}" ]; then
        if [ "${GHC_TMUX_STATUS_OFF_SCOPE:-local}" = global ]; then
          "$GHC_TMUX_REAL_TMUX" set -g status off
        else
          "$GHC_TMUX_REAL_TMUX" set -t "$GHC_TMUX_STATUS_OFF_TARGET" status off
        fi
      fi
      cat "$snapshot_output"
      exit "$result"
      ;;
  esac
fi
if [ -n "${GHC_TMUX_FAIL_FOLDED_ONCE:-}" ] && \
  [ ! -e "$GHC_TMUX_FAIL_FOLDED_ONCE" ]; then
  case "$*" in
    *client_name*refresh-client*)
      : >"$GHC_TMUX_FAIL_FOLDED_ONCE"
      exit 1
      ;;
  esac
fi
exec "$GHC_TMUX_REAL_TMUX" "$@"
