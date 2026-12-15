#!/bin/sh
printf '%s\n' "$*" >>"$GHC_SWAP_TMUX_CALLS"

if [ "${GHC_SWAP_FORCE_CONFLICT:-0}" = "1" ] \
  && [ "${1-}" = "if-shell" ] \
  && [ -n "${GHC_SWAP_REVISION_OPTION:-}" ]; then
  case "$*" in
    *"$GHC_SWAP_REVISION_OPTION"*)
      "$GHC_SWAP_REAL_TMUX" set -s "$GHC_SWAP_REVISION_OPTION" "forced-$$" || exit
      ;;
  esac
fi

if [ "${GHC_SWAP_DELAY_AFTER_CAS:-0}" = "1" ] \
  && [ "${1-}" = "if-shell" ] \
  && [ -n "${GHC_SWAP_REVISION_OPTION:-}" ] \
  && [ -n "${GHC_SWAP_DELAY_MARKER:-}" ] \
  && [ ! -e "$GHC_SWAP_DELAY_MARKER" ]; then
  case "$*" in
    *"$GHC_SWAP_REVISION_OPTION"*)
      output=$("$GHC_SWAP_REAL_TMUX" "$@")
      status=$?
      : >"$GHC_SWAP_DELAY_MARKER"
      if [ "${GHC_SWAP_REPLACE_AFTER_CAS:-0}" = "1" ]; then
        "$GHC_SWAP_REAL_TMUX" set -g '@GHC_SL_SESSION_ORDER' "$GHC_SWAP_REPLACEMENT_ORDER" ';' \
          set -s "$GHC_SWAP_REVISION_OPTION" replacement ';' \
          set -s "$GHC_SWAP_OPERATION_OPTION" replacement || exit
      fi
      sleep 3
      printf '%s\n' "$output"
      exit "$status"
      ;;
  esac
fi

if [ -n "${GHC_SWAP_BARRIER_DIR:-}" ] \
  && [ -n "${GHC_SWAP_WORKER_ID:-}" ]; then
  case "$*" in
    *__GHC_STATUS_NAVIGATION__*)
      seen="$GHC_SWAP_BARRIER_DIR/seen.$GHC_SWAP_WORKER_ID"
      if [ ! -e "$seen" ]; then
        output=$("$GHC_SWAP_REAL_TMUX" "$@")
        status=$?
        : >"$seen"
        : >"$GHC_SWAP_BARRIER_DIR/ready.$GHC_SWAP_WORKER_ID"
        attempts=0
        while [ ! -e "$GHC_SWAP_BARRIER_DIR/ready.one" ] \
          || [ ! -e "$GHC_SWAP_BARRIER_DIR/ready.two" ]; do
          attempts=$((attempts + 1))
          [ "$attempts" -le 200 ] || exit 124
          sleep 0.01
        done
        printf '%s\n' "$output"
        exit "$status"
      fi
      ;;
  esac
fi

exec "$GHC_SWAP_REAL_TMUX" "$@"
