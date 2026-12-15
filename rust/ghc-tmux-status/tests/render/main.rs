/*!
 * Status02 rendering through a live tmux server: width budgets and cache stability
 * of the session list, and session names that tmux would otherwise read as formats
 * or strftime sequences.
 */

#[path = "../common/mod.rs"]
mod common;

mod fixture;
mod formats;
mod session_names;
mod status_width;
