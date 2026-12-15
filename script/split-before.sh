#! /usr/bin/env sh

# tmux split-window -b: Herdr only splits right or down, so split, move the
# original pane past the new one, then focus the new pane. Every step names the
# pane explicitly, so a focus change while this runs cannot redirect it.

set -eu

pane=$HERDR_ACTIVE_PANE_ID
herdr=${HERDR_BIN_PATH:-herdr}

case ${1:-} in
  left)
    split=right
    back=left
    ;;
  up)
    split=down
    back=up
    ;;
  *)
    echo "usage: split-before.sh left|up" >&2
    exit 2
    ;;
esac

"$herdr" pane split "$pane" --direction "$split" >/dev/null
"$herdr" pane swap --direction "$split" --pane "$pane" >/dev/null
"$herdr" pane focus --direction "$back" --pane "$pane" >/dev/null
