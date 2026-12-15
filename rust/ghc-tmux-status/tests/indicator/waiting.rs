/*!
 * Waits: a window, its session item and the terminal title show a reported wait
 * beside running work, a bell folds into a wait in its own window, and pane borders
 * mark only hook-reported progress.
 */

use crate::common::repo_dir;
use crate::support::{
    IndicatorFixture, PANE_BORDER_STATE, assert_contains, assert_not_contains, assert_spinner_then,
    assert_spinner_title, decorator_style, item, monitor_bells, raw_item, strip_styles,
};

/**
 * A `wait` window in beta: one pane runs an application spinner, the other reports
 * a wait and then rings. Pane borders use panestatus02.
 */
fn waiting_window(fixture: &IndicatorFixture) -> (String, String) {
    monitor_bells(fixture);
    let config = repo_dir().join("conf/theme/panestatus02.tmux.conf");
    fixture
        .server
        .run(["source-file", config.to_str().expect("config path")]);
    let spinner_pane = fixture.server.run(
        "new-window -dP -F #{pane_id} -t beta -n wait"
            .split_whitespace()
            .chain(["sleep 30"]),
    );
    fixture.set_title(&spinner_pane, "⠋ worker");
    let waiting_pane = fixture.server.run(
        [
            "split-window",
            "-dP",
            "-F",
            "#{pane_id}",
            "-t",
            &spinner_pane,
        ]
        .into_iter()
        .chain(["printf '\\033]9;4;4\\007'; sleep 0.3; printf '\\007'; sleep 30"]),
    );
    fixture.wait_for_pb_state(&waiting_pane, "paused");
    fixture.wait_for_window_bell("beta:wait");
    (spinner_pane, waiting_pane)
}

/**
 * A window shows its running and waiting panes; a bell counts only where nothing
 * waits or runs. Pane borders mark only hook-reported progress.
 */
#[test]
fn a_window_shows_its_running_and_waiting_panes() {
    let fixture = IndicatorFixture::new("indicator-wait");
    let (spinner_pane, waiting_pane) = waiting_window(&fixture);
    let wait = fixture.global_option("@GHC_SYM_PANE_WAIT");
    let bell = fixture.global_option("@GHC_SYM_WIN_BELL");
    let raw = raw_item(&fixture, "beta:wait", "window-status-format");
    let waiting_item = strip_styles(&raw);
    assert_contains(
        &waiting_item,
        &format!("⠋ {wait} wait"),
        "window shows its running and waiting panes",
    );
    assert_not_contains(&waiting_item, &bell, "a bell folds into the window's wait");
    let wait_style = decorator_style(
        &fixture,
        "beta:wait",
        "@GHC_SL_BG_WIN_NAME",
        "@GHC_SL_FG_WIN_ICON_WAIT",
        "@GHC_SYM_PANE_WAIT",
    );
    assert_contains(
        &raw,
        &wait_style,
        "inactive wait keeps the window background",
    );
    assert_contains(
        &strip_styles(&fixture.format(&waiting_pane, "#{T:pane-border-format}")),
        &format!("/2 {wait} "),
        "pane border marks the wait before the title",
    );
    assert_eq!(
        fixture.format(&spinner_pane, PANE_BORDER_STATE),
        "",
        "pane border leaves an application spinner to pane_title"
    );

    fixture.publish_session_states();
    assert_eq!(
        fixture.format("beta", &fixture.membership('W', &fixture.beta_id)),
        "1",
        "sample contains waiting beta session"
    );
    assert_eq!(
        fixture.format("beta", &fixture.membership('R', &fixture.beta_id)),
        "1",
        "sample keeps the running pane beside the wait"
    );
    assert_eq!(
        fixture.format("beta", &fixture.membership('B', &fixture.beta_id)),
        "0",
        "a bell folds into the wait in its own window"
    );
    let item_prefix = fixture.beta_item_prefix();
    assert_spinner_then(
        &fixture.format("beta:wait", &item_prefix),
        &wait,
        "session item shows running and the wait",
    );
    assert_eq!(
        fixture.format("beta:wait", &format!("#{{w:{item_prefix}}}")),
        "4",
        "running and wait session item prefix width"
    );
    assert_contains(
        &fixture.session_states(),
        &format!("|2{}|", fixture.beta_id),
        "sampler publishes two states for the width guards",
    );
}

/**
 * A bell in another window adds the third state. Inactive session items share
 * styled prefixes for the wait and the bell, each in its theme colour.
 */
#[test]
fn a_bell_in_another_window_adds_a_third_session_state() {
    let fixture = IndicatorFixture::new("indicator-three-states");
    waiting_window(&fixture);
    let wait = fixture.global_option("@GHC_SYM_PANE_WAIT");
    let bell = fixture.global_option("@GHC_SYM_WIN_BELL");
    fixture.server.run(
        "new-window -dP -F #{pane_id} -t beta -n ring"
            .split_whitespace()
            .chain(["sleep 0.3; printf '\\007'; sleep 30"]),
    );
    fixture.wait_for_window_bell("beta:ring");
    fixture.publish_session_states();
    assert_eq!(
        fixture.format("beta", &fixture.membership('B', &fixture.beta_id)),
        "1",
        "a bell in another window adds its own state"
    );
    let item_prefix = fixture.beta_item_prefix();
    assert_spinner_then(
        &fixture.format("beta:wait", &item_prefix),
        &format!("{wait} {bell}"),
        "session item shows all three states",
    );
    assert_eq!(
        fixture.format("beta:wait", &format!("#{{w:{item_prefix}}}")),
        "6",
        "three-state session item prefix width"
    );
    assert_contains(
        &fixture.session_states(),
        &format!("|3{}|", fixture.beta_id),
        "sampler publishes three states for the width guards",
    );

    for state in ["WAIT", "BELL"] {
        let shared_prefix = fixture.server.run([
            "display-message",
            "-p",
            &format!("#{{E:@GHC_SESSION_{state}_PREFIX_FMT}}"),
        ]);
        let colour = fixture.global_option(&format!("@GHC_SL_FG_SESSION_ITEM_{state}"));
        assert_contains(
            &shared_prefix,
            &format!("bg={colour}"),
            &format!("shared {state} prefix colour"),
        );
    }
    assert_eq!(
        strip_styles(&fixture.server.run([
            "display-message",
            "-p",
            "#{E:@GHC_SESSION_WAIT_PREFIX_FMT}#{E:@GHC_SESSION_BELL_PREFIX_FMT}",
        ])),
        format!(" {wait} {bell}"),
        "shared prefixes draw their symbols"
    );

    assert_spinner_title(
        &fixture.format("beta:wait", "#{T:set-titles-string}"),
        &format!("{wait} {bell} beta:wait"),
        "sampled terminal title shows all three states",
    );
    fixture
        .server
        .run(["set-option", "-s", "@GHC_SL_SCHED_ACTIVE", "0"]);
    assert_eq!(
        fixture.format("beta:wait", "#{T:set-titles-string}"),
        format!("⠋ {wait} {bell} beta:wait"),
        "live terminal title shows all three states"
    );
}

/// Every window variant keeps its own background behind the wait.
#[test]
fn waits_keep_each_window_background() {
    let fixture = IndicatorFixture::new("indicator-wait-styles");
    waiting_window(&fixture);
    fixture.server.run(["select-window", "-t", "beta:wait"]);
    let active_style = decorator_style(
        &fixture,
        "beta:wait",
        "@GHC_SL_BG_WIN_ACTIVE_NAME",
        "@GHC_SL_FG_WIN_ACTIVE_ICON_WAIT",
        "@GHC_SYM_PANE_WAIT",
    );
    assert_contains(
        &raw_item(&fixture, "beta:wait", "window-status-current-format"),
        &active_style,
        "active wait keeps the window background",
    );

    fixture.server.run(["select-window", "-t", "beta:main"]);
    assert_eq!(
        fixture.format("beta:wait", "#{window_last_flag}"),
        "1",
        "waiting window is last"
    );
    let last_style = decorator_style(
        &fixture,
        "beta:wait",
        "@GHC_SL_BG_WIN_LAST_NAME",
        "@GHC_SL_FG_WIN_LAST_ICON_WAIT",
        "@GHC_SYM_PANE_WAIT",
    );
    assert_contains(
        &raw_item(&fixture, "beta:wait", "window-status-format"),
        &last_style,
        "last-window wait keeps the window background",
    );
}

#[test]
fn a_finished_wait_leaves_the_running_state() {
    let fixture = IndicatorFixture::new("indicator-wait-finished");
    let (_, waiting_pane) = waiting_window(&fixture);
    fixture.server.run(["kill-pane", "-t", &waiting_pane]);
    assert_contains(
        &item(&fixture, "beta:wait", "window-status-format"),
        "⠋ wait",
        "window keeps running after the wait",
    );
    fixture.publish_session_states();
    assert_eq!(
        fixture.format("beta", &fixture.membership('W', &fixture.beta_id)),
        "0",
        "finished wait leaves the sample"
    );
    assert_eq!(
        fixture.format("beta", &fixture.membership('R', &fixture.beta_id)),
        "1",
        "running returns to the sample"
    );
}

/// Reported progress no longer yields to a bell: a wait has its own state.
#[test]
fn reported_progress_wins_over_a_bell() {
    let fixture = IndicatorFixture::new("indicator-busy");
    monitor_bells(&fixture);
    let busy_pane = fixture.server.run(
        "new-window -dP -F #{pane_id} -t beta -n busy"
            .split_whitespace()
            .chain(["printf '\\033]9;4;3\\007'; sleep 0.3; printf '\\007'; sleep 30"]),
    );
    fixture.wait_for_pb_state(&busy_pane, "indeterminate");
    fixture.wait_for_window_bell("beta:busy");
    let bell = fixture.global_option("@GHC_SYM_WIN_BELL");
    let busy_item = item(&fixture, "beta:busy", "window-status-format");
    assert_contains(&busy_item, "⠋ busy", "reported progress wins over bell");
    assert_not_contains(&busy_item, &bell, "busy window omits lower-priority bell");
}
