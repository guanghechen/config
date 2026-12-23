/*!
 * Background work: an agent that only waits for background work to wake it reports
 * determinate progress pinned at 0%, which tmux reads as `normal`. It is the least
 * urgent state: windows, session items and the terminal title show it only where
 * nothing runs, waits or rings, so it never joins another state.
 */

use crate::support::{
    IndicatorFixture, PANE_BORDER_STATE, assert_contains, assert_not_contains, item, monitor_bells,
    strip_styles,
};

/// A `bg` window in beta whose pane reports background work.
fn background_window(fixture: &IndicatorFixture) -> String {
    let pane = fixture.server.run(
        "new-window -dP -F #{pane_id} -t beta -n bg"
            .split_whitespace()
            .chain(["printf '\\033]9;4;1;0\\007'; sleep 30"]),
    );
    fixture.wait_for_pb_state(&pane, "normal");
    pane
}

/// Background work alone shows on every surface, in one state's width.
#[test]
fn background_work_shows_where_nothing_else_does() {
    let fixture = IndicatorFixture::new("indicator-background");
    let pane = background_window(&fixture);
    let background = fixture.global_option("@GHC_SYM_PANE_BACKGROUND");
    assert_contains(
        &item(&fixture, "beta:bg", "window-status-format"),
        &format!("{background} bg"),
        "window shows background work",
    );
    assert_eq!(
        fixture.format(&pane, PANE_BORDER_STATE),
        format!("{background} "),
        "pane border marks background work"
    );

    fixture.publish_session_states();
    assert_eq!(
        fixture.format("beta", &fixture.membership('G', &fixture.beta_id)),
        "1",
        "sample contains the background session"
    );
    let item_prefix = fixture.beta_item_prefix();
    assert_eq!(
        strip_styles(&fixture.format("beta:bg", &item_prefix)),
        format!(" {background}"),
        "session item shows background work"
    );
    assert_eq!(
        fixture.format("beta:bg", &format!("#{{w:{item_prefix}}}")),
        "2",
        "background takes one state's width"
    );
    assert_not_contains(
        &fixture.session_states(),
        &format!("|2{}|", fixture.beta_id),
        "background never adds to the state count",
    );

    assert_eq!(
        fixture.format("beta:bg", "#{T:set-titles-string}"),
        format!("{background} beta:bg"),
        "sampled terminal title shows background work"
    );
    fixture
        .server
        .run(["set-option", "-s", "@GHC_SL_SCHED_ACTIVE", "0"]);
    assert_eq!(
        fixture.format("beta:bg", "#{T:set-titles-string}"),
        format!("{background} beta:bg"),
        "live terminal title shows background work"
    );
}

/**
 * A running pane or a bell hides background work in its window, a wait in another
 * window hides it in the session, and the pane border keeps reporting its own pane.
 */
#[test]
fn running_waits_and_bells_hide_background_work() {
    let fixture = IndicatorFixture::new("indicator-background-hidden");
    monitor_bells(&fixture);
    let pane = background_window(&fixture);
    let background = fixture.global_option("@GHC_SYM_PANE_BACKGROUND");

    let spinner = fixture.server.run([
        "split-window",
        "-dP",
        "-F",
        "#{pane_id}",
        "-t",
        &pane,
        "sleep 30",
    ]);
    fixture.set_title(&spinner, "⠋ worker");
    let running_item = item(&fixture, "beta:bg", "window-status-format");
    assert_contains(&running_item, "⠋ bg", "running wins in its window");
    assert_not_contains(&running_item, &background, "running hides background work");
    assert_eq!(
        fixture.format(&pane, PANE_BORDER_STATE),
        format!("{background} "),
        "pane border keeps its own pane's background work"
    );
    fixture.server.run(["kill-pane", "-t", &spinner]);

    let ringing = fixture.server.run(
        ["split-window", "-dP", "-F", "#{pane_id}", "-t", &pane]
            .into_iter()
            .chain(["sleep 0.3; printf '\\007'; sleep 30"]),
    );
    fixture.wait_for_window_bell("beta:bg");
    let bell = fixture.global_option("@GHC_SYM_WIN_BELL");
    let ringing_item = item(&fixture, "beta:bg", "window-status-format");
    assert_contains(&ringing_item, &bell, "the bell shows in its window");
    assert_not_contains(&ringing_item, &background, "a bell hides background work");
    fixture.server.run(["kill-pane", "-t", &ringing]);
    fixture.server.run(["kill-window", "-t", "beta:bg"]);

    let pane = background_window(&fixture);
    let waiting = fixture.server.run(
        "new-window -dP -F #{pane_id} -t beta -n wait"
            .split_whitespace()
            .chain(["printf '\\033]9;4;4\\007'; sleep 30"]),
    );
    fixture.wait_for_pb_state(&waiting, "paused");
    assert_contains(
        &item(&fixture, "beta:bg", "window-status-format"),
        &format!("{background} bg"),
        "a wait in another window leaves this window's background work",
    );
    fixture.publish_session_states();
    assert_eq!(
        fixture.format("beta", &fixture.membership('W', &fixture.beta_id)),
        "1",
        "the session reports the wait"
    );
    assert_eq!(
        fixture.format("beta", &fixture.membership('G', &fixture.beta_id)),
        "0",
        "a wait anywhere in the session hides background work"
    );
    assert_eq!(
        fixture.format(&pane, PANE_BORDER_STATE),
        format!("{background} "),
        "pane border still marks background work"
    );
}

/// Real progress from another program moves off 0%, so it is not background work.
#[test]
fn real_progress_is_not_background_work() {
    let fixture = IndicatorFixture::new("indicator-background-progress");
    let pane = fixture.server.run(
        "new-window -dP -F #{pane_id} -t beta -n build"
            .split_whitespace()
            .chain(["printf '\\033]9;4;1;40\\007'; sleep 30"]),
    );
    fixture.wait_for_pb_state(&pane, "normal");
    let background = fixture.global_option("@GHC_SYM_PANE_BACKGROUND");
    assert_not_contains(
        &item(&fixture, "beta:build", "window-status-format"),
        &background,
        "window ignores real progress",
    );
    assert_eq!(
        fixture.format(&pane, PANE_BORDER_STATE),
        "",
        "pane border ignores real progress"
    );
    fixture.publish_session_states();
    assert_eq!(
        fixture.format("beta", &fixture.membership('G', &fixture.beta_id)),
        "0",
        "the sample ignores real progress"
    );
}
