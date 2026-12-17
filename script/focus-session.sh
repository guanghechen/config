#! /usr/bin/env bash

function _ghc_tmux_focus_session_ {
  local direction=$1
  local status_renderer="$HOME/.config/tmux/bin/ghc-tmux-status"
  if [ ! -x "$status_renderer" ]; then
    tmux display-message "Session focus unavailable" >/dev/null 2>&1 || true
    return 0
  fi

  if "$status_renderer" session focus "$direction" >/dev/null 2>&1; then
    return 0
  fi

  # run-shell turns command output or a non-zero exit into view-mode, which
  # captures all pane input. Navigation failure must remain a status message.
  tmux display-message "Session focus failed" >/dev/null 2>&1 || true
}

_ghc_tmux_focus_session_ "$1"
