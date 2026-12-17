/*!
 * The tmux side of the running / waiting / bell indicators: format options from
 * conf/variable.tmux.conf and theme/general.tmux.conf evaluated by a real server,
 * and session states sampled by script/status-scheduler.sh.
 */

#[path = "../common/mod.rs"]
mod common;

mod decoration;
mod liveness;
mod state;
mod support;
mod waiting;
