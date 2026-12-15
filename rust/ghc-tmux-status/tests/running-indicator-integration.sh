#!/usr/bin/env bash
set -euo pipefail

repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
crate_dir="$repo_dir/rust/ghc-tmux-status"
tmp=$(mktemp -d /tmp/ghc-tmux-running-indicator-test.XXXXXX)
socket="$tmp/tmux.sock"

cleanup() {
  env -u TMUX tmux -S "$socket" kill-server 2>/dev/null || true
  rm -rf "$tmp"
}
trap cleanup EXIT

fail() {
  printf '%s\n' "$*" >&2
  exit 1
}

tmux_server() {
  env -u TMUX tmux -S "$socket" "$@"
}

assert_equal() {
  local expected=$1
  local actual=$2
  local context=$3
  if [ "$actual" != "$expected" ]; then
    fail "$context: expected '$expected', got '$actual'"
  fi
}

assert_format() {
  local expected=$1
  local target=$2
  local format=$3
  local context=$4
  assert_equal "$expected" \
    "$(tmux_server display-message -p -t "$target" "$format")" "$context"
}

assert_contains() {
  local value=$1
  local expected=$2
  local context=$3
  if [[ "$value" != *"$expected"* ]]; then
    fail "$context: expected '$value' to contain '$expected'"
  fi
}

assert_not_contains() {
  local value=$1
  local rejected=$2
  local context=$3
  if [[ "$value" = *"$rejected"* ]]; then
    fail "$context: expected '$value' not to contain '$rejected'"
  fi
}

assert_spinner_prefix() {
  local value=$1
  local context=$2
  case "$value" in
    " ⠋" | " ⠴") ;;
    *) fail "$context: expected a padded session spinner, got '$value'" ;;
  esac
}

assert_spinner_then() {
  local value=$1
  local rest=$2
  local context=$3
  case "$value" in
    " ⠋ $rest" | " ⠴ $rest") ;;
    *) fail "$context: expected a padded session spinner before '$rest', got '$value'" ;;
  esac
}

assert_spinner_title() {
  local value=$1
  local title=$2
  local context=$3
  case "$value" in
    "⠋ $title" | "⠴ $title") ;;
    *) fail "$context: expected a session spinner before '$title', got '$value'" ;;
  esac
}

strip_styles() {
  sed -E 's/#\[[^]]*\]//g'
}

wait_for_dead_pane() {
  local target=$1
  local state
  for _ in $(seq 1 100); do
    state=$(tmux_server display-message -p -t "$target" '#{pane_dead}')
    if [ "$state" = "1" ]; then
      return 0
    fi
    sleep 0.02
  done
  fail "pane $target did not become dead"
}

wait_for_pb_state() {
  local target=$1
  local expected=$2
  local state
  for _ in $(seq 1 100); do
    state=$(tmux_server display-message -p -t "$target" '#{pane_pb_state}')
    if [ "$state" = "$expected" ]; then
      return 0
    fi
    sleep 0.02
  done
  fail "pane $target did not report progress state $expected"
}

wait_for_window_bell() {
  local target=$1
  local flag
  for _ in $(seq 1 20); do
    flag=$(tmux_server display-message -p -t "$target" '#{window_bell_flag}')
    if [ "$flag" = "1" ]; then
      return 0
    fi
    sleep 0.1
  done
  fail "window $target did not record a bell"
}

publish_session_states() {
  local ttl_seconds=${1:-12}
  env \
    TMUX="$server_environment" \
    GHC_TMUX_STATUS_DRIVER_DELAY_SECONDS=0 \
    GHC_TMUX_STATUS_SESSION_STATE_TTL_SECONDS="$ttl_seconds" \
    "$repo_dir/script/status-scheduler.sh" \
    >/dev/null
}

tmux_server -f /dev/null new-session -d -s alpha -n main
beta_pane=$(tmux_server new-session -dP -F '#{pane_id}' -s beta -n main)
tmux_server source-file "$repo_dir/conf/variable.tmux.conf"
tmux_server source-file "$repo_dir/theme/catppuccin-mocha.tmux.conf"
tmux_server source-file "$repo_dir/conf/theme.tmux.conf"
terminal_title_format=$(
  sed -n \
    "s/^[[:space:]]*set[[:space:]][[:space:]]*-g[[:space:]][[:space:]]*set-titles-string[[:space:]][[:space:]]*'\(.*\)'$/\1/p" \
    "$repo_dir/tmux.conf"
)
if [ -z "$terminal_title_format" ]; then
  fail "set-titles-string format not found in tmux.conf"
fi
tmux_server set-option -g set-titles-string "$terminal_title_format"
tmux_server set-option -g @GHC_SL_MODE 02 ';' \
  set-option -s @GHC_SL_SCHED_ACTIVE 1
server_environment=$(tmux_server display-message -p '#{socket_path},#{pid},0')

session_running_prefix="#{=2:#{E:@GHC_SESSION_RUNNING_PREFIX_FMT}}"
assert_format "2" alpha "#{w:${session_running_prefix}}" \
  "session running prefix width"

alpha_id=$(tmux_server display-message -p -t alpha '#{session_id}')
beta_id=$(tmux_server display-message -p -t beta '#{session_id}')
alpha_running_membership_format="#{m:*|R${alpha_id}|*,#{@GHC_SL_SESSION_STATES}}"
alpha_running_format="#{&&:#{==:#{@GHC_SL_SCHED_ACTIVE},1},${alpha_running_membership_format}}"
alpha_running_prefix="#{?${alpha_running_format},${session_running_prefix},}"
beta_running_membership_format="#{m:*|R${beta_id}|*,#{@GHC_SL_SESSION_STATES}}"
beta_waiting_membership_format="#{m:*|W${beta_id}|*,#{@GHC_SL_SESSION_STATES}}"
beta_bell_membership_format="#{m:*|B${beta_id}|*,#{@GHC_SL_SESSION_STATES}}"
wait_symbol=$(tmux_server show-option -gqv @GHC_SYM_PANE_WAIT)

publish_session_states
assert_format "" alpha:main '#{E:@GHC_WINDOW_PREFIX_FMT}' "idle window"
assert_format "0" alpha "$alpha_running_format" "idle session"
assert_format "" alpha "$alpha_running_prefix" "idle session prefix"

# A running pane in another session must not leak into alpha's aggregate.
tmux_server select-pane -t "$beta_pane" -T '⠙ beta'
publish_session_states
assert_format "⠙ " beta:main '#{E:@GHC_WINDOW_PREFIX_FMT}' \
  "running window prefix in another session"
assert_format "0" alpha "$alpha_running_format" "target-session isolation"

# The same cached format changes with pane_title and sees non-active windows.
worker_pane=$(tmux_server new-window -dP -F '#{pane_id}' -t alpha -n worker)
tmux_server select-pane -t "$worker_pane" -T '⠸ alpha'
publish_session_states
assert_format "⠸ " alpha:worker '#{E:@GHC_WINDOW_PREFIX_FMT}' \
  "running worker window prefix"
assert_format "1" alpha "$alpha_running_format" "running session"
tmux_server set-option -g status-left "$alpha_running_prefix"
initial_session_prefix=$(tmux_server display-message -p -t alpha '#{T:status-left}')
assert_spinner_prefix "$initial_session_prefix" "running session prefix"

# Animation phase is derived from the existing one-second status clock. It
# advances without another scheduler sample or renderer/cache mutation.
advanced_session_prefix=$initial_session_prefix
for _ in $(seq 1 20); do
  sleep 0.1
  advanced_session_prefix=$(tmux_server display-message -p -t alpha '#{T:status-left}')
  if [ "$advanced_session_prefix" != "$initial_session_prefix" ]; then
    break
  fi
done
assert_spinner_prefix "$advanced_session_prefix" "advanced session spinner prefix"
if [ "$advanced_session_prefix" = "$initial_session_prefix" ]; then
  fail "session spinner did not advance from '$initial_session_prefix'"
fi

# Missing or malformed animation format degrades to no marker.
session_prefix_format=$(
  tmux_server show-option -gqv @GHC_SESSION_RUNNING_PREFIX_FMT
)
tmux_server set-option -gu @GHC_SESSION_RUNNING_PREFIX_FMT
assert_format "" alpha "$alpha_running_prefix" \
  "missing session spinner format"
tmux_server set-option -g @GHC_SESSION_RUNNING_PREFIX_FMT '#{broken'
assert_format "" alpha "$alpha_running_prefix" \
  "malformed session spinner format"
tmux_server set-option -g @GHC_SESSION_RUNNING_PREFIX_FMT \
  "$session_prefix_format"

tmux_server select-pane -t "$worker_pane" -T 'idle'
publish_session_states
assert_format "" alpha:worker '#{E:@GHC_WINDOW_PREFIX_FMT}' "settled worker window"
assert_format "0" alpha "$alpha_running_format" "settled session"
assert_format "" alpha "$alpha_running_prefix" "settled session prefix"

# remain-on-exit panes retain their last title and progress state; pane_dead must
# suppress stale spinners and waits.
dead_pane=$(
  tmux_server new-window -dP -F '#{pane_id}' -t alpha -n dead \
    "printf '\\033]9;4;4\\007'; sleep 1"
)
tmux_server set-option -w -t alpha:dead remain-on-exit on
tmux_server select-pane -t "$dead_pane" -T '⠋ stale'
wait_for_dead_pane "$dead_pane"
publish_session_states
assert_format "paused" "$dead_pane" '#{pane_pb_state}' "dead pane keeps its progress state"
assert_format "" "$dead_pane" '#{E:@GHC_PANE_RUNNING_FMT}' "dead pane frame"
assert_format "" "$dead_pane" '#{E:@GHC_PANE_WAITING_FMT}' "dead pane wait"
assert_format "" "$dead_pane" '#{E:@GHC_PANE_BORDER_STATE_FMT}' "dead pane border state"
assert_format "" alpha:dead '#{E:@GHC_WINDOW_PREFIX_FMT}' "dead pane window"

# A pane running an interactive shell drops progress once claude leaves the
# foreground, as after a killed Claude Code session: tmux itself keeps the state,
# and later jobs must not revive it. Panes started with a command keep progress
# until it ends (see the window below).
previous_shell=$(tmux_server show-option -gqv default-shell)
shell_home="$tmp/shell-home"
mkdir -p "$shell_home"
# An empty HOME keeps the user's shell startup files out of the login shell.
tmux_server set-option -g default-shell /bin/bash ';' \
  set-environment -g HOME "$shell_home" ';' \
  set-environment -g BASH_SILENCE_DEPRECATION_WARNING 1
shell_pane=$(tmux_server new-window -dP -F '#{pane_id}' -t alpha -n shell)
tmux_server set-environment -g HOME "$HOME" ';' \
  set-environment -gu BASH_SILENCE_DEPRECATION_WARNING
wait_for_foreground() {
  local target=$1
  local expected=$2
  for _ in $(seq 1 100); do
    if [ "$(tmux_server display-message -p -t "$target" '#{pane_current_command}')" = "$expected" ]; then
      return 0
    fi
    sleep 0.05
  done
  fail "pane $target did not bring $expected to the foreground"
}
# pane_current_command follows the executable's real name, and macOS kills copies
# of system binaries, so build a stand-in that reports progress only when given
# a state, then exits without clearing it. An optional second argument sets the
# terminal title first, so a test that observes the state also sees the title.
fake_claude="$tmp/bin/claude"
mkdir -p "$tmp/bin"
rustc -o "$fake_claude" - <<'RUST'
use std::io::Write;
fn main() {
    let mut args = std::env::args().skip(1);
    let state = args.next();
    if let Some(title) = args.next() {
        print!("\x1b]0;{title}\x07");
    }
    if let Some(state) = state {
        print!("\x1b]9;4;{state}\x07");
    }
    std::io::stdout().flush().unwrap();
    std::thread::sleep(std::time::Duration::from_secs(2));
}
RUST
wait_for_foreground "$shell_pane" bash
tmux_server send-keys -t "$shell_pane" "$fake_claude 3" Enter
wait_for_foreground "$shell_pane" claude
wait_for_pb_state "$shell_pane" indeterminate
assert_format "⠋ " "$shell_pane" '#{E:@GHC_PANE_RUNNING_FMT}' \
  "progress counts while claude holds the foreground"
assert_format "⠋ " "$shell_pane" '#{E:@GHC_PANE_BORDER_STATE_FMT}' "running claude border"
assert_format "⠋ " alpha:shell '#{E:@GHC_WINDOW_PREFIX_FMT}' "running claude"
wait_for_foreground "$shell_pane" bash
assert_format "indeterminate" "$shell_pane" '#{pane_pb_state}' "tmux keeps the stale progress"
assert_format "" "$shell_pane" '#{E:@GHC_PANE_RUNNING_FMT}' \
  "progress is stale once claude leaves the foreground"
assert_format "" "$shell_pane" '#{E:@GHC_PANE_BORDER_STATE_FMT}' "stale border state"
assert_format "" alpha:shell '#{E:@GHC_WINDOW_PREFIX_FMT}' "shell back at its prompt"
tmux_server send-keys -t "$shell_pane" "sleep 2" Enter
wait_for_foreground "$shell_pane" sleep
assert_format "" "$shell_pane" '#{E:@GHC_PANE_RUNNING_FMT}' \
  "a later job does not revive stale progress"
assert_format "" alpha:shell '#{E:@GHC_WINDOW_PREFIX_FMT}' "unrelated job after claude"
# Idle Codex does not report progress, so it must not revive Claude's running
# state left in the same pane.
cp "$fake_claude" "$tmp/bin/codex"
wait_for_foreground "$shell_pane" bash
tmux_server send-keys -t "$shell_pane" "$tmp/bin/codex" Enter
wait_for_foreground "$shell_pane" codex
assert_format "indeterminate" "$shell_pane" '#{pane_pb_state}' "codex keeps the previous job's progress"
assert_format "" "$shell_pane" '#{E:@GHC_PANE_RUNNING_FMT}' "idle codex frame"
assert_format "" "$shell_pane" '#{E:@GHC_PANE_WAITING_FMT}' "idle codex wait"
assert_format "" "$shell_pane" '#{E:@GHC_PANE_BORDER_STATE_FMT}' "idle codex border"
assert_format "" "$shell_pane" '#{E:@GHC_WINDOW_PREFIX_FMT}' "idle codex window"
assert_format "" "$shell_pane" '#{E:@GHC_SESSION_LIVE_STATE_FMT}' "idle codex live title state"
publish_session_states
assert_format "0" "$shell_pane" "$alpha_running_format" "idle codex sampled session"
assert_format "" "$shell_pane" '#{E:@GHC_SESSION_SAMPLED_STATE_FMT}' "idle codex sampled title state"
# Codex hooks report only waits on the user, which count while codex holds the
# foreground.
wait_for_foreground "$shell_pane" bash
tmux_server send-keys -t "$shell_pane" "$tmp/bin/codex 4" Enter
wait_for_foreground "$shell_pane" codex
wait_for_pb_state "$shell_pane" paused
assert_format "1" "$shell_pane" '#{E:@GHC_PANE_WAITING_FMT}' \
  "a wait counts while codex holds the foreground"
wait_for_foreground "$shell_pane" bash
assert_format "" "$shell_pane" '#{E:@GHC_PANE_WAITING_FMT}' \
  "a wait is stale once codex leaves the foreground"
# Pi reports running and paused itself, like Claude Code, and clears stale
# progress when it starts. Its `π - ` terminal title identifies it: the
# foreground name is `pi` on Linux, which other programs can share, and `node`
# on macOS. send-keys types only ASCII, so the pane's printf builds the title.
pi_title="\"\$(printf '\\317\\200 - project')\""
cp "$fake_claude" "$tmp/bin/pi"
tmux_server send-keys -t "$shell_pane" "$tmp/bin/pi 3 $pi_title" Enter
wait_for_foreground "$shell_pane" pi
wait_for_pb_state "$shell_pane" indeterminate
assert_format "π - project" "$shell_pane" '#{pane_title}' "pi sets its title"
assert_format "⠋ " "$shell_pane" '#{E:@GHC_PANE_RUNNING_FMT}' \
  "progress counts while pi holds the foreground"
assert_format "⠋ " alpha:shell '#{E:@GHC_WINDOW_PREFIX_FMT}' "running pi"
wait_for_foreground "$shell_pane" bash
tmux_server send-keys -t "$shell_pane" "$tmp/bin/pi 4 $pi_title" Enter
wait_for_foreground "$shell_pane" pi
wait_for_pb_state "$shell_pane" paused
assert_format "1" "$shell_pane" '#{E:@GHC_PANE_WAITING_FMT}' \
  "a wait counts while pi holds the foreground"
wait_for_foreground "$shell_pane" bash
assert_format "" "$shell_pane" '#{E:@GHC_PANE_WAITING_FMT}' \
  "a wait is stale once pi leaves the foreground"
# Another program named pi lacks the title, so its progress does not count.
tmux_server send-keys -t "$shell_pane" "$tmp/bin/pi 3 other" Enter
wait_for_foreground "$shell_pane" pi
wait_for_pb_state "$shell_pane" indeterminate
assert_format "" "$shell_pane" '#{E:@GHC_PANE_RUNNING_FMT}' \
  "a program named pi without pi's title does not count"
wait_for_foreground "$shell_pane" bash
# On macOS pi holds the foreground as node; the title identifies it there too.
# The stand-in stays off PATH so it cannot shadow a real node.
mkdir -p "$tmp/macos-bin"
cp "$fake_claude" "$tmp/macos-bin/node"
tmux_server send-keys -t "$shell_pane" "$tmp/macos-bin/node 4 $pi_title" Enter
wait_for_foreground "$shell_pane" node
wait_for_pb_state "$shell_pane" paused
assert_format "1" "$shell_pane" '#{E:@GHC_PANE_WAITING_FMT}' \
  "a wait counts while pi holds the foreground as node"
wait_for_foreground "$shell_pane" bash
tmux_server send-keys -t "$shell_pane" "$tmp/macos-bin/node 3 other" Enter
wait_for_foreground "$shell_pane" node
wait_for_pb_state "$shell_pane" indeterminate
assert_format "" "$shell_pane" '#{E:@GHC_PANE_RUNNING_FMT}' \
  "node without pi's title does not count"
# bash -c runs the list without exec, so the shell stays the foreground group leader
# while the command runs; the pane's start command keeps its progress valid.
command_pane=$(
  tmux_server new-window -dP -F '#{pane_id}' -t alpha -n command \
    "printf '\\033]9;4;3\\007'; sleep 3; true"
)
wait_for_pb_state "$command_pane" indeterminate
wait_for_foreground "$command_pane" bash
assert_format "⠋ " "$command_pane" '#{E:@GHC_PANE_RUNNING_FMT}' \
  "a command pane keeps progress while its shell leads the foreground"
tmux_server kill-window -t alpha:command ';' \
  kill-window -t alpha:shell ';' \
  set-option -g default-shell "$previous_shell"

# The configured current-window item preserves the original idle layout and
# prepends the live frame only while running. A theme-only reload also replaces
# any stale decorator format from before the reverse-color styling change.
tmux_server set-option -g @GHC_WINDOW_PREFIX_FMT 'stale-prefix'
tmux_server source-file "$repo_dir/conf/theme.tmux.conf"
assert_not_contains \
  "$(tmux_server show-option -gqv @GHC_WINDOW_PREFIX_FMT)" \
  'stale-prefix' "theme reload replaces cached window decorators"
tmux_server select-pane -t beta:main -T 'idle'
idle_window_item=$(
  tmux_server display-message -p -t beta:main \
    '#{T:window-status-current-format}' | strip_styles
)
assert_contains "$idle_window_item" "main | " "idle window item matches baseline layout"

tmux_server select-pane -t beta:main -T '⠧ beta'
running_window_item=$(
  tmux_server display-message -p -t beta:main \
    '#{T:window-status-current-format}' | strip_styles
)
assert_contains "$running_window_item" "⠧ main | " "running window frame before title"

# Window items consume pane_title directly, so a frame change needs no scheduler
# sample or Rust cache rewrite.
tmux_server select-pane -t beta:main -T '⠇ beta'
spun_window_item=$(
  tmux_server display-message -p -t beta:main \
    '#{T:window-status-current-format}' | strip_styles
)
assert_contains "$spun_window_item" "⠇ main | " "advanced spinner frame before title"
assert_not_contains "$spun_window_item" "⠧" "stale window spinner frame"
publish_session_states

# Window state is mutually exclusive: spinner wins over bell, while zoom remains
# an independent decorator. Session items and the terminal title preserve both
# evidence types.
tmux_server set-window-option -g monitor-bell on
tmux_server set-option -g bell-action any
tmux_server new-window -d -t beta -n alert \
  "sleep 0.3; printf '\\007'; sleep 10"
alert_pane=$(tmux_server display-message -p -t beta:alert '#{pane_id}')
tmux_server select-pane -t "$alert_pane" -T 'idle alert'
tmux_server split-window -d -t beta:alert 'sleep 10'
tmux_server resize-pane -Z -t "$alert_pane"
wait_for_window_bell beta:alert
bell_symbol=$(tmux_server show-option -gqv @GHC_SYM_WIN_BELL)
zoom_symbol=$(tmux_server show-option -gqv @GHC_SYM_WIN_ZOOM)
publish_session_states
assert_format "1" beta "$beta_running_membership_format" \
  "sample contains running beta session"
assert_format "1" beta "$beta_bell_membership_format" \
  "sample contains belling beta session"
beta_session_item_prefix="#{?#{==:#{@GHC_SL_SCHED_ACTIVE},1},#{?${beta_running_membership_format},${session_running_prefix},}#{?${beta_waiting_membership_format}, ${wait_symbol},}#{?${beta_bell_membership_format}, ${bell_symbol},},}"
session_item_prefix=$(
  tmux_server display-message -p -t beta:alert "$beta_session_item_prefix"
)
assert_spinner_then "$session_item_prefix" "$bell_symbol" \
  "session item shows running and bell states"
assert_format "4" beta:alert "#{w:${beta_session_item_prefix}}" \
  "combined session item prefix width"
decorated_window_item=$(
  tmux_server display-message -p -t beta:alert \
    '#{T:window-status-format}' | strip_styles
)
decorated_window_item_raw=$(
  tmux_server display-message -p -t beta:alert \
    '#{T:window-status-format}'
)
assert_contains "$decorated_window_item" \
  "$bell_symbol $zoom_symbol alert" \
  "bell-only window state before zoom and title"
assert_contains "$decorated_window_item_raw" "nobold]alert" \
  "inactive window state restores non-bold title style"
for decorator in BELL ZOOM; do
  decorator_style=$(
    tmux_server display-message -p -t beta:alert \
      "#[fg=#{@GHC_SL_BG_WIN_ICON_${decorator}},bg=#{@GHC_SL_FG_WIN_ICON_${decorator}},reverse,bold]#{@GHC_SYM_WIN_${decorator}}"
  )
  assert_contains "$decorated_window_item_raw" "$decorator_style" \
    "inactive $decorator swaps colors with reverse"
done
terminal_title_before=$(
  tmux_server display-message -p -t beta:alert '#{pane_title}'
)
terminal_title=$(
  tmux_server display-message -p -t beta:alert '#{T:set-titles-string}'
)
assert_spinner_title "$terminal_title" "$bell_symbol beta:alert" \
  "terminal title keeps another window's bell beside running"
assert_equal "$terminal_title_before" \
  "$(tmux_server display-message -p -t beta:alert '#{pane_title}')" \
  "terminal title does not rewrite pane title"

tmux_server select-pane -t "$alert_pane" -T '⠋ alert'
decorated_window_item=$(
  tmux_server display-message -p -t beta:alert \
    '#{T:window-status-format}' | strip_styles
)
assert_contains "$decorated_window_item" \
  "⠋ $zoom_symbol alert" \
  "window spinner wins over bell before zoom and title"
assert_not_contains "$decorated_window_item" "$bell_symbol" \
  "running window omits lower-priority bell"
publish_session_states
assert_format "0" beta "$beta_bell_membership_format" \
  "a bell folds into running in its own window"
# The live title applies the same window rule and keeps only the first frame.
tmux_server set-option -s @GHC_SL_SCHED_ACTIVE 0
assert_format "⠇ beta:alert" beta:alert '#{T:set-titles-string}' \
  "live terminal title folds a bell into running in its own window"
tmux_server set-option -s @GHC_SL_SCHED_ACTIVE 1

tmux_server select-pane -t beta:main -T 'idle'
tmux_server select-pane -t "$alert_pane" -T 'idle'
publish_session_states
assert_format "0" beta "$beta_running_membership_format" \
  "settled beta session is not running"
assert_format "1" beta "$beta_bell_membership_format" \
  "settled beta session retains bell"
assert_equal " $bell_symbol" \
  "$(tmux_server display-message -p -t beta:alert "$beta_session_item_prefix")" \
  "settled session item retains bell without spinner"
terminal_title=$(
  tmux_server display-message -p -t beta:alert '#{T:set-titles-string}'
)
assert_equal "$bell_symbol beta:alert" "$terminal_title" \
  "settled session falls back to bell in terminal title"
assert_not_contains \
  "$(tmux_server show-option -sqv @GHC_SL_SESSION_STATES)" \
  "|R${beta_id}|" \
  "bell and zoom do not imply running"
assert_contains \
  "$(tmux_server show-option -sqv @GHC_SL_SESSION_STATES)" \
  "|B${beta_id}|" \
  "bell evidence remains in sampled session state"

# Zoom keeps the active palette while reverse makes its background opaque.
tmux_server select-window -t beta:alert
active_window_item_raw=$(
  tmux_server display-message -p -t beta:alert \
    '#{T:window-status-current-format}'
)
active_zoom_style=$(
  tmux_server display-message -p -t beta:alert \
    '#[fg=#{@GHC_SL_BG_WIN_ACTIVE_ICON_ZOOM},bg=#{@GHC_SL_FG_WIN_ACTIVE_ICON_ZOOM},reverse,bold]#{@GHC_SYM_WIN_ZOOM}'
)
assert_contains "$active_window_item_raw" "$active_zoom_style" \
  "active zoom swaps colors with reverse"

tmux_server select-window -t beta:main
assert_format "1" beta:alert '#{window_last_flag}' "zoomed window is last"
last_window_item_raw=$(
  tmux_server display-message -p -t beta:alert '#{T:window-status-format}'
)
last_zoom_style=$(
  tmux_server display-message -p -t beta:alert \
    '#[fg=#{@GHC_SL_BG_WIN_LAST_ICON_ZOOM},bg=#{@GHC_SL_FG_WIN_LAST_ICON_ZOOM},reverse,bold]#{@GHC_SYM_WIN_ZOOM}'
)
assert_contains "$last_window_item_raw" "$last_zoom_style" \
  "last-window zoom swaps colors with reverse"

# Window items, session items and the terminal title show the set of their panes'
# states. A bell counts only in a window that neither waits nor runs. Pane borders
# mark only hook-reported progress.
tmux_server source-file "$repo_dir/conf/theme/panestatus02.tmux.conf"
spinner_pane=$(tmux_server new-window -dP -F '#{pane_id}' -t beta -n wait 'sleep 30')
tmux_server select-pane -t "$spinner_pane" -T '⠋ worker'
waiting_pane=$(
  tmux_server split-window -dP -F '#{pane_id}' -t "$spinner_pane" \
    "printf '\\033]9;4;4\\007'; sleep 0.3; printf '\\007'; sleep 30"
)
wait_for_pb_state "$waiting_pane" paused
wait_for_window_bell beta:wait
waiting_window_item=$(
  tmux_server display-message -p -t beta:wait \
    '#{T:window-status-format}' | strip_styles
)
assert_contains "$waiting_window_item" "⠋ $wait_symbol wait" \
  "window shows its running and waiting panes"
assert_not_contains "$waiting_window_item" "$bell_symbol" \
  "a bell folds into the window's wait"
wait_style=$(
  tmux_server display-message -p -t beta:wait \
    '#[fg=#{@GHC_SL_BG_WIN_NAME},bg=#{@GHC_SL_FG_WIN_ICON_WAIT},reverse,bold]#{@GHC_SYM_PANE_WAIT}'
)
assert_contains \
  "$(tmux_server display-message -p -t beta:wait '#{T:window-status-format}')" \
  "$wait_style" "inactive wait keeps the window background"
assert_contains \
  "$(tmux_server display-message -p -t "$waiting_pane" '#{T:pane-border-format}' | strip_styles)" \
  "/2 $wait_symbol " "pane border marks the wait before the title"
assert_format "" "$spinner_pane" '#{E:@GHC_PANE_BORDER_STATE_FMT}' \
  "pane border leaves an application spinner to pane_title"
publish_session_states
assert_format "1" beta "$beta_waiting_membership_format" \
  "sample contains waiting beta session"
assert_format "1" beta "$beta_running_membership_format" \
  "sample keeps the running pane beside the wait"
assert_format "0" beta "$beta_bell_membership_format" \
  "a bell folds into the wait in its own window"
assert_spinner_then \
  "$(tmux_server display-message -p -t beta:wait "$beta_session_item_prefix")" \
  "$wait_symbol" "session item shows running and the wait"
assert_format "4" beta:wait "#{w:${beta_session_item_prefix}}" \
  "running and wait session item prefix width"
assert_contains "$(tmux_server show-option -sqv @GHC_SL_SESSION_STATES)" "|2${beta_id}|" \
  "sampler publishes two states for the width guards"
ring_pane=$(
  tmux_server new-window -dP -F '#{pane_id}' -t beta -n ring \
    "sleep 0.3; printf '\\007'; sleep 30"
)
wait_for_window_bell beta:ring
publish_session_states
assert_format "1" beta "$beta_bell_membership_format" \
  "a bell in another window adds its own state"
assert_spinner_then \
  "$(tmux_server display-message -p -t beta:wait "$beta_session_item_prefix")" \
  "$wait_symbol $bell_symbol" "session item shows all three states"
assert_format "6" beta:wait "#{w:${beta_session_item_prefix}}" \
  "three-state session item prefix width"
assert_contains "$(tmux_server show-option -sqv @GHC_SL_SESSION_STATES)" "|3${beta_id}|" \
  "sampler publishes three states for the width guards"
# Inactive session items share these styled prefixes; each keeps its theme colour.
for state in WAIT BELL; do
  shared_prefix=$(tmux_server display-message -p "#{E:@GHC_SESSION_${state}_PREFIX_FMT}")
  assert_contains "$shared_prefix" \
    "bg=$(tmux_server show-option -gqv "@GHC_SL_FG_SESSION_ITEM_${state}")" \
    "shared $state prefix colour"
done
assert_equal " $wait_symbol $bell_symbol" \
  "$(tmux_server display-message -p '#{E:@GHC_SESSION_WAIT_PREFIX_FMT}#{E:@GHC_SESSION_BELL_PREFIX_FMT}' | strip_styles)" \
  "shared prefixes draw their symbols"
assert_spinner_title \
  "$(tmux_server display-message -p -t beta:wait '#{T:set-titles-string}')" \
  "$wait_symbol $bell_symbol beta:wait" "sampled terminal title shows all three states"
tmux_server set-option -s @GHC_SL_SCHED_ACTIVE 0
assert_format "⠋ $wait_symbol $bell_symbol beta:wait" beta:wait '#{T:set-titles-string}' \
  "live terminal title shows all three states"
tmux_server set-option -s @GHC_SL_SCHED_ACTIVE 1
tmux_server kill-pane -t "$ring_pane"

# Every window variant keeps its own background behind the wait.
tmux_server select-window -t beta:wait
active_wait_style=$(
  tmux_server display-message -p -t beta:wait \
    '#[fg=#{@GHC_SL_BG_WIN_ACTIVE_NAME},bg=#{@GHC_SL_FG_WIN_ACTIVE_ICON_WAIT},reverse,bold]#{@GHC_SYM_PANE_WAIT}'
)
assert_contains \
  "$(tmux_server display-message -p -t beta:wait '#{T:window-status-current-format}')" \
  "$active_wait_style" "active wait keeps the window background"
tmux_server select-window -t beta:main
assert_format "1" beta:wait '#{window_last_flag}' "waiting window is last"
last_wait_style=$(
  tmux_server display-message -p -t beta:wait \
    '#[fg=#{@GHC_SL_BG_WIN_LAST_NAME},bg=#{@GHC_SL_FG_WIN_LAST_ICON_WAIT},reverse,bold]#{@GHC_SYM_PANE_WAIT}'
)
assert_contains \
  "$(tmux_server display-message -p -t beta:wait '#{T:window-status-format}')" \
  "$last_wait_style" "last-window wait keeps the window background"

# A finished wait leaves the running pane's state.
tmux_server kill-pane -t "$waiting_pane"
assert_contains \
  "$(tmux_server display-message -p -t beta:wait '#{T:window-status-format}' | strip_styles)" \
  "⠋ wait" "window keeps running after the wait"
publish_session_states
assert_format "0" beta "$beta_waiting_membership_format" \
  "finished wait leaves the sample"
assert_format "1" beta "$beta_running_membership_format" \
  "running returns to the sample"
tmux_server kill-window -t beta:wait

# Reported progress no longer yields to bell: a wait has its own state.
busy_pane=$(
  tmux_server new-window -dP -F '#{pane_id}' -t beta -n busy \
    "printf '\\033]9;4;3\\007'; sleep 0.3; printf '\\007'; sleep 30"
)
wait_for_pb_state "$busy_pane" indeterminate
wait_for_window_bell beta:busy
busy_window_item=$(
  tmux_server display-message -p -t beta:busy \
    '#{T:window-status-format}' | strip_styles
)
assert_contains "$busy_window_item" "⠋ busy" "reported progress wins over bell"
assert_not_contains "$busy_window_item" "$bell_symbol" \
  "busy window omits lower-priority bell"
tmux_server kill-window -t beta:busy

# A delayed expiry may clear only its own sample, never a newer refresh.
tmux_server select-pane -t alpha:main -T '⠴ expiring'
publish_session_states 0.3
assert_format "1" alpha "$alpha_running_format" "sampled running session"
old_sample=$(tmux_server show-option -sqv @GHC_SL_SESSION_STATES)
sleep 0.1
publish_session_states 0.8
refreshed_sample=$(tmux_server show-option -sqv @GHC_SL_SESSION_STATES)
if [ "$old_sample" = "$refreshed_sample" ]; then
  fail "running-session sample token did not refresh"
fi
sleep 0.3
assert_equal "$refreshed_sample" \
  "$(tmux_server show-option -sqv @GHC_SL_SESSION_STATES)" \
  "old delayed timer preserves refreshed sample"
sleep 0.6
assert_equal "" \
  "$(tmux_server show-option -sqv @GHC_SL_SESSION_STATES)" \
  "refreshed running-session sample expires"
assert_format "" alpha "$alpha_running_prefix" "expired session prefix"

publish_session_states
refreshed_session_prefix=$(
  tmux_server display-message -p -t alpha "$alpha_running_prefix"
)
assert_spinner_prefix "$refreshed_session_prefix" "refreshed session prefix"
tmux_server set-option -s @GHC_SL_SCHED_ACTIVE 0
assert_format "" alpha "$alpha_running_prefix" \
  "fenced scheduler hides session marker"
assert_format "⠴ alpha:main" alpha:main '#{T:set-titles-string}' \
  "inactive scheduler falls back to live session state in terminal title"
publish_session_states
assert_equal "" \
  "$(tmux_server show-option -sqv @GHC_SL_SESSION_STATES)" \
  "inactive lifecycle clears sampled sessions"

# With a valid lifecycle the driver hands its publication to the renderer, which
# carries it in the tick's first mutation queue; the driver itself only reads the
# scheduler snapshot. A HOME whose deployed renderer path points at the freshly
# built debug binary keeps this check on the current sources.
cargo build --quiet --manifest-path "$crate_dir/Cargo.toml"
renderer_home="$tmp/home"
mkdir -p "$renderer_home/.config/tmux/bin"
ln -s "$crate_dir/target/debug/ghc-tmux-status" \
  "$renderer_home/.config/tmux/bin/ghc-tmux-status"
real_tmux=$(command -v tmux)
mkdir -p "$tmp/bin"
cat >"$tmp/bin/tmux" <<'EOF'
#!/bin/sh
caller=$(ps -o comm= -p "$PPID" 2>/dev/null)
printf '%s\t%s\n' "${caller##*/}" "$*" >>"$GHC_TMUX_CALL_LOG"
case "$*" in *"${GHC_TMUX_FAIL_MATCH:-__never__}"*) exit 1 ;; esac
exec "$GHC_TMUX_REAL_TMUX" "$@"
EOF
chmod +x "$tmp/bin/tmux"
tmux_calls="$tmp/tmux-calls"

publish_through_driver() {
  : >"$tmux_calls"
  env \
    TMUX="$server_environment" \
    HOME="$renderer_home" \
    PATH="$tmp/bin:$PATH" \
    GHC_TMUX_REAL_TMUX="$real_tmux" \
    GHC_TMUX_CALL_LOG="$tmux_calls" \
    GHC_TMUX_STATUS_DRIVER_DELAY_SECONDS=0 \
    "$@" \
    "$repo_dir/script/status-scheduler.sh" \
    >/dev/null
}

count_calls() {
  local caller=$1
  local pattern=$2
  rg -c "^${caller}"$'\t'"${pattern}" "$tmux_calls" || echo 0
}

tmux_server set-option -s @GHC_SL_SCHED_ACTIVE 1 ';' \
  set-option -s @GHC_SL_SCHED_GEN 9 ';' \
  set-option -s @GHC_SL_METRIC_SCHED '9:1:9999999999:0' ';' \
  set-option -s @GHC_SL_HEARTBEAT_SCHED '9:1:9999999999:0'
tmux_server select-pane -t alpha:main -T '⠴ renderer-owned'
publish_through_driver
renderer_sample=$(tmux_server show-option -sqv @GHC_SL_SESSION_STATES)
assert_contains "$renderer_sample" "|R${alpha_id}|" "renderer-owned publication"
assert_equal "1" "$(count_calls bash '')" "driver tmux calls on the renderer path"
assert_equal "0" "$(count_calls bash 'run-shell -bC -d ')" "driver publication on the renderer path"
assert_equal "1" "$(count_calls ghc-tmux-status 'run-shell -bC -d ')" \
  "renderer publications per owned tick"

# A failed scheduler snapshot never starts the renderer, so the driver publishes.
publish_through_driver GHC_TMUX_FAIL_MATCH=@GHC_SL_HEARTBEAT_SCHED
driver_sample=$(tmux_server show-option -sqv @GHC_SL_SESSION_STATES)
assert_contains "$driver_sample" "|R${alpha_id}|" "driver publication after snapshot failure"
if [ "$driver_sample" = "$renderer_sample" ]; then
  fail "snapshot failure did not refresh the sample"
fi
assert_equal "1" "$(count_calls bash 'run-shell -bC -d ')" \
  "driver publications after snapshot failure"
assert_equal "0" "$(count_calls ghc-tmux-status '')" \
  "renderer calls after snapshot failure"

# Fake renderers model each side of the handoff: a normal exit without an
# acknowledgement hands publication back to the driver; an acknowledgement
# transfers it for good; an abnormal exit keeps the generation fence and never
# falls back.
make_renderer_home() {
  local name=$1
  local body=$2
  local home="$tmp/renderer-$name"
  mkdir -p "$home/.config/tmux/bin"
  printf '#!/bin/sh\n%s\n' "$body" \
    >"$home/.config/tmux/bin/ghc-tmux-status"
  chmod +x "$home/.config/tmux/bin/ghc-tmux-status"
  printf '%s\n' "$home"
}

for silent_status in 0 1; do
  silent_home=$(make_renderer_home "silent-$silent_status" "exit $silent_status")
  before=$(tmux_server show-option -sqv @GHC_SL_SESSION_STATES)
  publish_through_driver HOME="$silent_home"
  after=$(tmux_server show-option -sqv @GHC_SL_SESSION_STATES)
  assert_contains "$after" "|R${alpha_id}|" "fallback after silent renderer exit $silent_status"
  if [ "$after" = "$before" ]; then
    fail "silent renderer exit $silent_status did not refresh the sample"
  fi
  assert_equal "1" "$(count_calls bash 'run-shell -bC -d ')" \
    "driver fallbacks after silent renderer exit $silent_status"
done

ack_home=$(make_renderer_home ack-only "printf '%s\\n' __GHC_SESSION_STATES_V2_TAKEN__")
before=$(tmux_server show-option -sqv @GHC_SL_SESSION_STATES)
publish_through_driver HOME="$ack_home"
assert_equal "$before" "$(tmux_server show-option -sqv @GHC_SL_SESSION_STATES)" \
  "acknowledged publication is never repeated by the driver"
assert_equal "0" "$(count_calls bash 'run-shell -bC -d ')" "driver publication after acknowledgement"

# Only the exact acknowledgement line transfers publication.
garbage_home=$(make_renderer_home garbage "printf '%s\\n' __GHC_SESSION_STATES_V1_TAKEN__")
publish_through_driver HOME="$garbage_home"
assert_equal "1" "$(count_calls bash 'run-shell -bC -d ')" \
  "driver fallback after an unrecognized acknowledgement"

# An ack that exists but cannot be fully read proves neither handoff outcome, so the
# driver never repeats a publication the renderer may already have made. The first
# renderer makes its acknowledged ack file unopenable; the second leaves a partial line.
unreadable_home=$(make_renderer_home unreadable-ack '
printf "%s\n" __GHC_SESSION_STATES_V2_TAKEN__
fields=${TMUX#*,}
chmod 000 "${TMPDIR:-/tmp}/ghc-tmux-status-scheduler-$(id -u)-${fields%%,*}.lock.ack.$PPID" \
  && : >"$GHC_TEST_ACK_BLOCKED"')
partial_home=$(make_renderer_home partial-ack "printf '%s' __GHC_SESSION_STATES_V2_TAKEN__")
ack_blocked="$tmp/ack-blocked"
for unknown_home in "$unreadable_home" "$partial_home"; do
  before=$(tmux_server show-option -sqv @GHC_SL_SESSION_STATES)
  publish_through_driver HOME="$unknown_home" GHC_TEST_ACK_BLOCKED="$ack_blocked"
  assert_equal "$before" "$(tmux_server show-option -sqv @GHC_SL_SESSION_STATES)" \
    "unknown acknowledgement keeps the sample: $unknown_home"
  assert_equal "0" "$(count_calls bash 'run-shell -bC -d ')" \
    "driver publication after an unknown acknowledgement: $unknown_home"
done
if [ ! -e "$ack_blocked" ]; then
  fail "unreadable-ack renderer did not block its ack file"
fi

panic_home=$(make_renderer_home panic "exit 101")
publish_through_driver HOME="$panic_home"
assert_equal "0" "$(count_calls bash 'run-shell -bC -d ')" "driver publication after abnormal exit"
assert_equal "0" "$(tmux_server show-option -sqv @GHC_SL_SCHED_ACTIVE)" \
  "abnormal renderer exit keeps the generation fence"
tmux_server set-option -s @GHC_SL_SCHED_ACTIVE 1

printf '%s\n' "running indicator integration: ok"
