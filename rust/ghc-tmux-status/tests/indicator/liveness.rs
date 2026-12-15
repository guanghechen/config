/*!
 * Progress liveness. tmux keeps a pane's reported progress until the next report,
 * so a killed agent leaves it to every later job in the pane. Progress counts only
 * while its reporter holds the foreground, or while a pane's start command runs.
 */

use crate::support::{
    IndicatorFixture, PANE_BORDER_STATE, PANE_RUNNING, PANE_WAITING, SESSION_LIVE_STATE,
    SESSION_SAMPLED_STATE, WINDOW_PREFIX,
};

/**
 * Types pi's terminal title as the pane's printf builds it: send-keys types only
 * ASCII.
 */
const PI_TITLE_ARG: &str = r#""$(printf '\317\200 - project')""#;

/// Runs `agent` in `pane` with its arguments and waits for it to take the foreground.
fn launch(fixture: &IndicatorFixture, pane: &str, agent: &std::path::Path, args: &str) {
    let name = agent
        .file_name()
        .and_then(|name| name.to_str())
        .expect("agent name");
    let command = format!("{} {args}", agent.display());
    fixture.type_command(pane, command.trim_end());
    fixture.wait_for_foreground(pane, name);
}

/**
 * A shell pane drops progress once claude leaves the foreground, as after a killed
 * Claude Code session: tmux itself keeps the state, and neither a later job nor an
 * idle codex, which reports no progress, may revive it.
 */
#[test]
fn stale_claude_progress_stays_stale_under_later_jobs() {
    let fixture = IndicatorFixture::new("indicator-claude");
    let shell = fixture.shell_pane();
    let claude = fixture.agent("bin", "claude");
    launch(&fixture, &shell, &claude, "3");
    fixture.wait_for_pb_state(&shell, "indeterminate");
    assert_eq!(
        fixture.format(&shell, PANE_RUNNING),
        "⠋ ",
        "progress counts while claude holds the foreground"
    );
    assert_eq!(
        fixture.format(&shell, PANE_BORDER_STATE),
        "⠋ ",
        "running claude border"
    );
    assert_eq!(
        fixture.format("alpha:shell", WINDOW_PREFIX),
        "⠋ ",
        "running claude"
    );

    fixture.wait_for_foreground(&shell, "bash");
    assert_eq!(
        fixture.format(&shell, "#{pane_pb_state}"),
        "indeterminate",
        "tmux keeps the stale progress"
    );
    assert_eq!(
        fixture.format(&shell, PANE_RUNNING),
        "",
        "progress is stale once claude leaves the foreground"
    );
    assert_eq!(
        fixture.format(&shell, PANE_BORDER_STATE),
        "",
        "stale border state"
    );
    assert_eq!(
        fixture.format("alpha:shell", WINDOW_PREFIX),
        "",
        "shell back at its prompt"
    );

    fixture.type_command(&shell, "sleep 2");
    fixture.wait_for_foreground(&shell, "sleep");
    assert_eq!(
        fixture.format(&shell, PANE_RUNNING),
        "",
        "a later job does not revive stale progress"
    );
    assert_eq!(
        fixture.format("alpha:shell", WINDOW_PREFIX),
        "",
        "unrelated job after claude"
    );

    let codex = fixture.agent("bin", "codex");
    fixture.wait_for_foreground(&shell, "bash");
    launch(&fixture, &shell, &codex, "");
    assert_eq!(
        fixture.format(&shell, "#{pane_pb_state}"),
        "indeterminate",
        "codex keeps the previous job's progress"
    );
    assert_eq!(fixture.format(&shell, PANE_RUNNING), "", "idle codex frame");
    assert_eq!(fixture.format(&shell, PANE_WAITING), "", "idle codex wait");
    assert_eq!(
        fixture.format(&shell, PANE_BORDER_STATE),
        "",
        "idle codex border"
    );
    assert_eq!(
        fixture.format(&shell, WINDOW_PREFIX),
        "",
        "idle codex window"
    );
    assert_eq!(
        fixture.format(&shell, SESSION_LIVE_STATE),
        "",
        "idle codex live title state"
    );
    fixture.publish_session_states();
    assert_eq!(
        fixture.format(&shell, &fixture.running(&fixture.alpha_id)),
        "0",
        "idle codex sampled session"
    );
    assert_eq!(
        fixture.format(&shell, SESSION_SAMPLED_STATE),
        "",
        "idle codex sampled title state"
    );
}

/// Codex hooks report only waits on the user, which count while codex holds the foreground.
#[test]
fn a_codex_wait_counts_while_codex_holds_the_foreground() {
    let fixture = IndicatorFixture::new("indicator-codex-wait");
    let shell = fixture.shell_pane();
    let codex = fixture.agent("bin", "codex");
    launch(&fixture, &shell, &codex, "4");
    fixture.wait_for_pb_state(&shell, "paused");
    assert_eq!(
        fixture.format(&shell, PANE_WAITING),
        "1",
        "a wait counts while codex holds the foreground"
    );
    fixture.wait_for_foreground(&shell, "bash");
    assert_eq!(
        fixture.format(&shell, PANE_WAITING),
        "",
        "a wait is stale once codex leaves the foreground"
    );
}

/**
 * Pi reports running and paused itself, like Claude Code, and clears stale progress
 * when it starts. Its `π - ` terminal title identifies it: the foreground name is
 * `pi` on Linux, which other programs can share, and `node` on macOS.
 */
#[test]
fn pi_progress_counts_under_its_title() {
    let fixture = IndicatorFixture::new("indicator-pi");
    let shell = fixture.shell_pane();
    let pi = fixture.agent("bin", "pi");
    launch(&fixture, &shell, &pi, &format!("3 {PI_TITLE_ARG}"));
    fixture.wait_for_pb_state(&shell, "indeterminate");
    assert_eq!(
        fixture.format(&shell, "#{pane_title}"),
        "π - project",
        "pi sets its title"
    );
    assert_eq!(
        fixture.format(&shell, PANE_RUNNING),
        "⠋ ",
        "progress counts while pi holds the foreground"
    );
    assert_eq!(
        fixture.format("alpha:shell", WINDOW_PREFIX),
        "⠋ ",
        "running pi"
    );

    fixture.wait_for_foreground(&shell, "bash");
    launch(&fixture, &shell, &pi, &format!("4 {PI_TITLE_ARG}"));
    fixture.wait_for_pb_state(&shell, "paused");
    assert_eq!(
        fixture.format(&shell, PANE_WAITING),
        "1",
        "a wait counts while pi holds the foreground"
    );
    fixture.wait_for_foreground(&shell, "bash");
    assert_eq!(
        fixture.format(&shell, PANE_WAITING),
        "",
        "a wait is stale once pi leaves the foreground"
    );
}

/// Another program named pi lacks the title, so its progress does not count.
#[test]
fn a_program_named_pi_without_the_title_does_not_count() {
    let fixture = IndicatorFixture::new("indicator-pi-other");
    let shell = fixture.shell_pane();
    let pi = fixture.agent("bin", "pi");
    launch(&fixture, &shell, &pi, "3 other");
    fixture.wait_for_pb_state(&shell, "indeterminate");
    assert_eq!(
        fixture.format(&shell, PANE_RUNNING),
        "",
        "a program named pi without pi's title does not count"
    );
}

/**
 * On macOS pi holds the foreground as node; the title identifies it there too. The
 * stand-in stays off PATH so it cannot shadow a real node.
 */
#[test]
fn pi_running_as_node_counts_under_its_title() {
    let fixture = IndicatorFixture::new("indicator-pi-node");
    let shell = fixture.shell_pane();
    let node = fixture.agent("macos-bin", "node");
    launch(&fixture, &shell, &node, &format!("4 {PI_TITLE_ARG}"));
    fixture.wait_for_pb_state(&shell, "paused");
    assert_eq!(
        fixture.format(&shell, PANE_WAITING),
        "1",
        "a wait counts while pi holds the foreground as node"
    );
    fixture.wait_for_foreground(&shell, "bash");
    launch(&fixture, &shell, &node, "3 other");
    fixture.wait_for_pb_state(&shell, "indeterminate");
    assert_eq!(
        fixture.format(&shell, PANE_RUNNING),
        "",
        "node without pi's title does not count"
    );
}

/**
 * bash -c runs the list without exec, so the shell stays the foreground group
 * leader while the command runs; the pane's start command keeps its progress valid.
 */
#[test]
fn a_command_pane_keeps_progress_while_its_shell_leads() {
    let fixture = IndicatorFixture::new("indicator-command");
    fixture
        .server
        .run(["set-option", "-g", "default-shell", "/bin/bash"]);
    let command_pane = fixture.server.run(
        "new-window -dP -F #{pane_id} -t alpha -n command"
            .split_whitespace()
            .chain(["printf '\\033]9;4;3\\007'; sleep 3; true"]),
    );
    fixture.wait_for_pb_state(&command_pane, "indeterminate");
    fixture.wait_for_foreground(&command_pane, "bash");
    assert_eq!(
        fixture.format(&command_pane, PANE_RUNNING),
        "⠋ ",
        "a command pane keeps progress while its shell leads the foreground"
    );
}
