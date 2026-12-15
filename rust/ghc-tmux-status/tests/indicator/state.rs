/*!
 * Pane and session state formats: window prefixes from pane titles, sampled session
 * aggregates and their animated marker, and dead panes.
 */

use std::time::{Duration, Instant};

use crate::common::wait_until;
use crate::support::{
    IndicatorFixture, PANE_BORDER_STATE, PANE_RUNNING, PANE_WAITING, SESSION_LIVE_STATE,
    SESSION_RUNNING_PREFIX, WINDOW_PREFIX, assert_spinner_prefix,
};

/// A detached `worker` window in alpha whose pane runs an application spinner.
fn running_worker(fixture: &IndicatorFixture) -> String {
    let worker = fixture
        .server
        .run("new-window -dP -F #{pane_id} -t alpha -n worker".split_whitespace());
    fixture.set_title(&worker, "⠸ alpha");
    fixture.publish_session_states();
    worker
}

#[test]
fn idle_sessions_and_windows_show_no_running_state() {
    let fixture = IndicatorFixture::new("indicator-idle");
    assert_eq!(
        fixture.format("alpha", &format!("#{{w:{SESSION_RUNNING_PREFIX}}}")),
        "2",
        "session running prefix width"
    );
    fixture.publish_session_states();
    assert_eq!(
        fixture.format("alpha:main", WINDOW_PREFIX),
        "",
        "idle window"
    );
    assert_eq!(
        fixture.format("alpha", &fixture.running(&fixture.alpha_id)),
        "0",
        "idle session"
    );
    assert_eq!(
        fixture.format("alpha", &fixture.running_prefix(&fixture.alpha_id)),
        "",
        "idle session prefix"
    );
}

#[test]
fn a_running_pane_marks_only_its_own_session() {
    let fixture = IndicatorFixture::new("indicator-isolation");
    fixture.set_title(&fixture.beta_pane, "⠙ beta");
    fixture.publish_session_states();
    assert_eq!(
        fixture.format("beta:main", WINDOW_PREFIX),
        "⠙ ",
        "running window prefix in another session"
    );
    assert_eq!(
        fixture.format("alpha", &fixture.running(&fixture.alpha_id)),
        "0",
        "target-session isolation"
    );
}

/// The same cached format changes with pane_title and sees non-active windows.
#[test]
fn a_running_background_window_marks_its_session() {
    let fixture = IndicatorFixture::new("indicator-background");
    running_worker(&fixture);
    assert_eq!(
        fixture.format("alpha:worker", WINDOW_PREFIX),
        "⠸ ",
        "running worker window prefix"
    );
    assert_eq!(
        fixture.format("alpha", &fixture.running(&fixture.alpha_id)),
        "1",
        "running session"
    );
    fixture.server.run([
        "set-option",
        "-g",
        "status-left",
        &fixture.running_prefix(&fixture.alpha_id),
    ]);
    assert_spinner_prefix(
        &fixture.format("alpha", "#{T:status-left}"),
        "running session prefix",
    );
}

/**
 * The animation phase derives from the existing one-second status clock. It
 * advances without another scheduler sample or renderer / cache mutation.
 */
#[test]
fn the_session_marker_animates_with_the_status_clock() {
    let fixture = IndicatorFixture::new("indicator-animation");
    running_worker(&fixture);
    fixture.server.run([
        "set-option",
        "-g",
        "status-left",
        &fixture.running_prefix(&fixture.alpha_id),
    ]);
    let status_left = || fixture.format("alpha", "#{T:status-left}");
    let initial = status_left();
    assert_spinner_prefix(&initial, "running session prefix");
    let started = Instant::now();
    let mut advanced = initial.clone();
    wait_until("the session spinner to advance", || {
        advanced = status_left();
        advanced != initial
    });
    assert!(
        started.elapsed() < Duration::from_secs(2),
        "the session spinner took {:?} to advance on a one-second clock",
        started.elapsed()
    );
    assert_spinner_prefix(&advanced, "advanced session spinner prefix");
}

/// A missing or malformed animation format degrades to no marker.
#[test]
fn a_missing_or_malformed_spinner_format_shows_no_marker() {
    let fixture = IndicatorFixture::new("indicator-malformed");
    running_worker(&fixture);
    let running_prefix = fixture.running_prefix(&fixture.alpha_id);
    assert_eq!(
        fixture.format("alpha", &fixture.running(&fixture.alpha_id)),
        "1",
        "alpha runs before its marker format breaks"
    );
    fixture
        .server
        .run(["set-option", "-gu", "@GHC_SESSION_RUNNING_PREFIX_FMT"]);
    assert_eq!(
        fixture.format("alpha", &running_prefix),
        "",
        "missing session spinner format"
    );
    fixture.server.run([
        "set-option",
        "-g",
        "@GHC_SESSION_RUNNING_PREFIX_FMT",
        "#{broken",
    ]);
    assert_eq!(
        fixture.format("alpha", &running_prefix),
        "",
        "malformed session spinner format"
    );
}

#[test]
fn a_settled_pane_clears_its_session() {
    let fixture = IndicatorFixture::new("indicator-settled");
    let worker = running_worker(&fixture);
    assert_eq!(
        fixture.format("alpha", &fixture.running(&fixture.alpha_id)),
        "1",
        "alpha runs before its worker settles"
    );
    fixture.set_title(&worker, "idle");
    fixture.publish_session_states();
    assert_eq!(
        fixture.format("alpha:worker", WINDOW_PREFIX),
        "",
        "settled worker window"
    );
    assert_eq!(
        fixture.format("alpha", &fixture.running(&fixture.alpha_id)),
        "0",
        "settled session"
    );
    assert_eq!(
        fixture.format("alpha", &fixture.running_prefix(&fixture.alpha_id)),
        "",
        "settled session prefix"
    );
}

/**
 * remain-on-exit panes retain their last title and progress state; pane_dead must
 * suppress stale spinners and waits, in the pane and in its session.
 */
#[test]
fn dead_panes_suppress_stale_spinners_and_waits() {
    let fixture = IndicatorFixture::new("indicator-dead");
    // Set before the pane starts: its command ends within a second.
    fixture
        .server
        .run(["set-option", "-g", "remain-on-exit", "on"]);
    let dead_pane = fixture.server.run(
        "new-window -dP -F #{pane_id} -t alpha -n dead"
            .split_whitespace()
            .chain(["printf '\\033]9;4;4\\007'; sleep 1"]),
    );
    fixture.set_title(&dead_pane, "⠋ stale");
    wait_until("the pane to die", || {
        fixture.format(&dead_pane, "#{pane_dead}") == "1"
    });
    fixture.publish_session_states();
    assert_eq!(
        fixture.format(&dead_pane, "#{pane_pb_state}"),
        "paused",
        "dead pane keeps its progress state"
    );
    assert_eq!(
        fixture.format(&dead_pane, PANE_RUNNING),
        "",
        "dead pane frame"
    );
    assert_eq!(
        fixture.format(&dead_pane, PANE_WAITING),
        "",
        "dead pane wait"
    );
    assert_eq!(
        fixture.format(&dead_pane, PANE_BORDER_STATE),
        "",
        "dead pane border state"
    );
    assert_eq!(
        fixture.format("alpha:dead", WINDOW_PREFIX),
        "",
        "dead pane window"
    );
    /*
     * The original sequence kept this window open while later checks sampled alpha;
     * a separate server keeps that evidence here.
     */
    assert_eq!(
        fixture.format("alpha", &fixture.running(&fixture.alpha_id)),
        "0",
        "a dead pane does not mark its sampled session"
    );
    assert_eq!(
        fixture.format("alpha", SESSION_LIVE_STATE),
        "",
        "a dead pane does not mark its live session state"
    );
}
