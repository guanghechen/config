/*!
 * Shared harness for the tmux integration tests.
 *
 * Every test owns its workspace, tmux servers and clients. Dropping them kills the
 * servers and removes the workspace, so a failed assertion cleans up like a pass.
 * Each target uses part of the harness, hence the allowances.
 */
#![allow(dead_code, unused_imports)]

mod client;
mod config;
mod fixture;
mod process;
mod server;
mod wait;

pub use client::{ControlClient, TerminalClient};
pub use config::{load_status02, terminal_title_format};
pub use fixture::{
    TmuxHome, Workspace, outside_tmux, path_with, read_text, real_tmux, renderer_binary, repo_dir,
    text, which, write_executable,
};
pub use process::{BoundedCommand, assert_success, bounded_wait, bounded_wait_with_output, signal};
pub use server::TmuxServer;
pub use wait::{wait_for_match, wait_for_value, wait_until};
