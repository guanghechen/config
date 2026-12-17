/*!
 * script/focus-session.sh and script/swap-session.sh run the renderer from
 * run-shell, which turns command output or a non-zero exit into view-mode. Both
 * must stay silent, succeed, and report renderer trouble as a status message.
 */

use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::PathBuf;
use std::process::Output;

use crate::common::{
    BoundedCommand, TmuxHome, Workspace, outside_tmux, path_with, read_text, repo_dir,
    write_executable,
};
use crate::support::assert_silent_success;

/// A deployed renderer that records its arguments, writes to both streams and fails by default.
const RECORDING_RENDERER: &str = r#"#!/bin/sh
printf '%s\n' "$*" >>"$GHC_TEST_RENDERER_CALLS"
printf '%s\n' 'renderer stdout must not reach run-shell'
printf '%s\n' 'renderer stderr must not reach run-shell' >&2
exit "${GHC_TEST_RENDERER_EXIT:-1}"
"#;

/// A tmux stand-in that only records its arguments.
const RECORDING_TMUX: &str = r#"#!/bin/sh
printf '%s\n' "$*" >>"$GHC_TEST_TMUX_CALLS"
"#;

struct WrapperFixture {
    workspace: Workspace,
    home: TmuxHome,
    bin: PathBuf,
}

impl WrapperFixture {
    fn new(name: &str) -> Self {
        let workspace = Workspace::new(name);
        let home = TmuxHome::new(&workspace, "home");
        write_executable(&home.renderer_path(), RECORDING_RENDERER);
        let bin = workspace.join("bin");
        write_executable(&bin.join("tmux"), RECORDING_TMUX);
        Self {
            workspace,
            home,
            bin,
        }
    }

    /// Runs `script` toward `direction`; `renderer_exit` overrides the renderer's failure.
    fn run(&self, script: &str, direction: &str, renderer_exit: Option<&str>) -> Output {
        let mut command = outside_tmux("bash");
        command
            .arg(repo_dir().join("script").join(script))
            .arg(direction)
            .env("HOME", self.home.path())
            .env("PATH", path_with(&self.bin))
            .env(
                "GHC_TEST_RENDERER_CALLS",
                self.workspace.join("renderer-calls"),
            )
            .env("GHC_TEST_TMUX_CALLS", self.workspace.join("tmux-calls"));
        if let Some(exit) = renderer_exit {
            command.env("GHC_TEST_RENDERER_EXIT", exit);
        }
        command.bounded_output()
    }

    fn renderer_calls(&self) -> String {
        read_text(&self.workspace.join("renderer-calls"))
    }

    fn tmux_calls(&self) -> String {
        read_text(&self.workspace.join("tmux-calls"))
    }
}

#[test]
fn focus_failure_becomes_a_status_message() {
    let wrapper = WrapperFixture::new("focus-wrapper-failure");
    let output = wrapper.run("focus-session.sh", "prev", None);
    assert_silent_success(&output, "failed focus");
    assert_eq!(wrapper.tmux_calls(), "display-message Session focus failed");
    assert_eq!(
        wrapper.renderer_calls(),
        "session focus prev",
        "the renderer runs once with the requested target"
    );
}

#[test]
fn focus_success_stays_silent() {
    let wrapper = WrapperFixture::new("focus-wrapper-success");
    let output = wrapper.run("focus-session.sh", "next", Some("0"));
    assert_silent_success(&output, "successful focus");
    assert_eq!(
        wrapper.tmux_calls(),
        "",
        "a successful focus emits no message"
    );
    assert_eq!(wrapper.renderer_calls(), "session focus next");
}

#[test]
fn focus_without_a_renderer_reports_it_unavailable() {
    let wrapper = WrapperFixture::new("focus-wrapper-unavailable");
    fs::set_permissions(
        wrapper.home.renderer_path(),
        fs::Permissions::from_mode(0o644),
    )
    .expect("make renderer non-executable");
    let output = wrapper.run("focus-session.sh", "prev", None);
    assert_silent_success(&output, "unavailable focus");
    assert_eq!(
        wrapper.tmux_calls(),
        "display-message Session focus unavailable"
    );
}

#[test]
fn swap_failure_becomes_a_status_message() {
    let wrapper = WrapperFixture::new("swap-wrapper-failure");
    let output = wrapper.run("swap-session.sh", "prev", None);
    assert_silent_success(&output, "failed swap");
    assert_eq!(wrapper.tmux_calls(), "display-message Session swap failed");
    assert_eq!(
        wrapper.renderer_calls(),
        "session swap prev",
        "the renderer runs once with the requested direction"
    );
}

#[test]
fn swap_success_stays_silent() {
    let wrapper = WrapperFixture::new("swap-wrapper-success");
    let output = wrapper.run("swap-session.sh", "next", Some("0"));
    assert_silent_success(&output, "successful swap");
    assert_eq!(
        wrapper.tmux_calls(),
        "",
        "a successful swap emits no message"
    );
    assert_eq!(wrapper.renderer_calls(), "session swap next");
}

#[test]
fn swap_without_a_renderer_reports_it_unavailable() {
    let wrapper = WrapperFixture::new("swap-wrapper-unavailable");
    fs::set_permissions(
        wrapper.home.renderer_path(),
        fs::Permissions::from_mode(0o644),
    )
    .expect("make renderer non-executable");
    let output = wrapper.run("swap-session.sh", "prev", None);
    assert_silent_success(&output, "unavailable swap");
    assert_eq!(
        wrapper.tmux_calls(),
        "display-message Session swap unavailable"
    );
}
