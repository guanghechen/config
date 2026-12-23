/*!
 * The tmux side of the running / waiting / bell / background indicators: format
 * options from variable.tmux.conf and theme/general.tmux.conf evaluated by a real
 * server, and session states sampled by script/status-scheduler.sh.
 */

#[path = "../common/mod.rs"]
mod common;

mod background;
mod decoration;
mod liveness;
mod state;
mod support;
mod waiting;
