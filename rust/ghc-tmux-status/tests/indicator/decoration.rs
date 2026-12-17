/*!
 * Window items, session items and the terminal title around bells and zoom. Each
 * shows the set of its panes' states: a live frame when a pane runs and a bell only
 * where nothing runs or waits. Zoom is an independent decorator.
 */

use crate::common::repo_dir;
use crate::support::{
    IndicatorFixture, assert_contains, assert_not_contains, assert_spinner_then,
    assert_spinner_title, decorator_style, item, monitor_bells, raw_item, strip_styles,
};

/// The live frame in beta's current window, which the window item reads directly.
const BETA_FRAME: &str = "⠇ beta";

/**
 * A zoomed two-pane `alert` window in beta whose idle pane rings once. Beta's main
 * window runs, so the session has running and bell evidence in separate windows.
 */
fn ring_alert_window(fixture: &IndicatorFixture) -> String {
    fixture.set_title(&fixture.beta_pane, BETA_FRAME);
    monitor_bells(fixture);
    fixture.server.run(
        "new-window -d -t beta -n alert"
            .split_whitespace()
            .chain(["sleep 0.3; printf '\\007'; sleep 10"]),
    );
    let alert_pane = fixture.format("beta:alert", "#{pane_id}");
    fixture.set_title(&alert_pane, "idle alert");
    fixture
        .server
        .run(["split-window", "-d", "-t", "beta:alert", "sleep 10"]);
    fixture.server.run(["resize-pane", "-Z", "-t", &alert_pane]);
    fixture.wait_for_window_bell("beta:alert");
    alert_pane
}

/**
 * A theme-only reload replaces any stale decorator format from before the
 * reverse-color styling change.
 */
#[test]
fn a_theme_reload_replaces_a_stale_window_decorator() {
    let fixture = IndicatorFixture::new("indicator-theme-reload");
    fixture
        .server
        .run(["set-option", "-g", "@GHC_WINDOW_PREFIX_FMT", "stale-prefix"]);
    let theme = repo_dir().join("theme/general.tmux.conf");
    fixture
        .server
        .run(["source-file", theme.to_str().expect("theme path")]);
    assert_not_contains(
        &fixture.global_option("@GHC_WINDOW_PREFIX_FMT"),
        "stale-prefix",
        "theme reload replaces cached window decorators",
    );
}

/**
 * The current-window item keeps the idle layout and prepends the live frame only
 * while running. It consumes pane_title directly, so a frame change needs no
 * scheduler sample or Rust cache rewrite.
 */
#[test]
fn the_current_window_item_leads_with_the_live_frame() {
    let fixture = IndicatorFixture::new("indicator-current-item");
    let current_item = || item(&fixture, "beta:main", "window-status-current-format");
    fixture.set_title("beta:main", "idle");
    assert_contains(
        &current_item(),
        "main | ",
        "idle window item matches baseline layout",
    );
    fixture.set_title("beta:main", "⠧ beta");
    assert_contains(
        &current_item(),
        "⠧ main | ",
        "running window frame before title",
    );
    fixture.set_title("beta:main", BETA_FRAME);
    let spun = current_item();
    assert_contains(&spun, "⠇ main | ", "advanced spinner frame before title");
    assert_not_contains(&spun, "⠧", "stale window spinner frame");
}

/**
 * Session items and the terminal title keep both evidence types when a bell rings
 * beside running work, while the ringing window's item shows bell before zoom.
 */
#[test]
fn a_bell_beside_running_work_shows_both_states() {
    let fixture = IndicatorFixture::new("indicator-bell-beside-running");
    ring_alert_window(&fixture);
    let bell = fixture.global_option("@GHC_SYM_WIN_BELL");
    let zoom = fixture.global_option("@GHC_SYM_WIN_ZOOM");
    fixture.publish_session_states();
    assert_eq!(
        fixture.format("beta", &fixture.membership('R', &fixture.beta_id)),
        "1",
        "sample contains running beta session"
    );
    assert_eq!(
        fixture.format("beta", &fixture.membership('B', &fixture.beta_id)),
        "1",
        "sample contains belling beta session"
    );
    let item_prefix = fixture.beta_item_prefix();
    assert_spinner_then(
        &fixture.format("beta:alert", &item_prefix),
        &bell,
        "session item shows running and bell states",
    );
    assert_eq!(
        fixture.format("beta:alert", &format!("#{{w:{item_prefix}}}")),
        "4",
        "combined session item prefix width"
    );

    let raw = raw_item(&fixture, "beta:alert", "window-status-format");
    assert_contains(
        &strip_styles(&raw),
        &format!("{bell} {zoom} alert"),
        "bell-only window state before zoom and title",
    );
    assert_contains(
        &raw,
        "nobold]alert",
        "inactive window state restores non-bold title style",
    );
    for decorator in ["BELL", "ZOOM"] {
        let style = decorator_style(
            &fixture,
            "beta:alert",
            &format!("@GHC_SL_BG_WIN_ICON_{decorator}"),
            &format!("@GHC_SL_FG_WIN_ICON_{decorator}"),
            &format!("@GHC_SYM_WIN_{decorator}"),
        );
        assert_contains(
            &raw,
            &style,
            &format!("inactive {decorator} swaps colors with reverse"),
        );
    }

    let pane_title = fixture.format("beta:alert", "#{pane_title}");
    assert_spinner_title(
        &fixture.format("beta:alert", "#{T:set-titles-string}"),
        &format!("{bell} beta:alert"),
        "terminal title keeps another window's bell beside running",
    );
    assert_eq!(
        fixture.format("beta:alert", "#{pane_title}"),
        pane_title,
        "terminal title does not rewrite pane title"
    );
}

/// Window state is mutually exclusive: a spinner wins over the window's own bell.
#[test]
fn a_running_window_folds_its_own_bell() {
    let fixture = IndicatorFixture::new("indicator-bell-folds");
    let alert_pane = ring_alert_window(&fixture);
    let bell = fixture.global_option("@GHC_SYM_WIN_BELL");
    let zoom = fixture.global_option("@GHC_SYM_WIN_ZOOM");
    fixture.set_title(&alert_pane, "⠋ alert");
    let decorated = item(&fixture, "beta:alert", "window-status-format");
    assert_contains(
        &decorated,
        &format!("⠋ {zoom} alert"),
        "window spinner wins over bell before zoom and title",
    );
    assert_not_contains(
        &decorated,
        &bell,
        "running window omits lower-priority bell",
    );
    fixture.publish_session_states();
    assert_eq!(
        fixture.format("beta", &fixture.membership('B', &fixture.beta_id)),
        "0",
        "a bell folds into running in its own window"
    );
    // The live title applies the same window rule and keeps only the first frame.
    fixture
        .server
        .run(["set-option", "-s", "@GHC_SL_SCHED_ACTIVE", "0"]);
    assert_eq!(
        fixture.format("beta:alert", "#{T:set-titles-string}"),
        "⠇ beta:alert",
        "live terminal title folds a bell into running in its own window"
    );
}

/// Bell and zoom do not imply running: a settled session keeps only its bell.
#[test]
fn a_settled_session_keeps_its_bell() {
    let fixture = IndicatorFixture::new("indicator-bell-settled");
    let alert_pane = ring_alert_window(&fixture);
    let bell = fixture.global_option("@GHC_SYM_WIN_BELL");
    fixture.set_title("beta:main", "idle");
    fixture.set_title(&alert_pane, "idle");
    fixture.publish_session_states();
    assert_eq!(
        fixture.format("beta", &fixture.membership('R', &fixture.beta_id)),
        "0",
        "settled beta session is not running"
    );
    assert_eq!(
        fixture.format("beta", &fixture.membership('B', &fixture.beta_id)),
        "1",
        "settled beta session retains bell"
    );
    assert_eq!(
        fixture.format("beta:alert", &fixture.beta_item_prefix()),
        format!(" {bell}"),
        "settled session item retains bell without spinner"
    );
    assert_eq!(
        fixture.format("beta:alert", "#{T:set-titles-string}"),
        format!("{bell} beta:alert"),
        "settled session falls back to bell in terminal title"
    );
    let states = fixture.session_states();
    assert_not_contains(
        &states,
        &format!("|R{}|", fixture.beta_id),
        "bell and zoom do not imply running",
    );
    assert_contains(
        &states,
        &format!("|B{}|", fixture.beta_id),
        "bell evidence remains in sampled session state",
    );
}

/// Zoom keeps the window's palette while reverse makes its background opaque.
#[test]
fn zoom_keeps_each_window_palette() {
    let fixture = IndicatorFixture::new("indicator-zoom");
    ring_alert_window(&fixture);
    fixture.server.run(["select-window", "-t", "beta:alert"]);
    let active_style = decorator_style(
        &fixture,
        "beta:alert",
        "@GHC_SL_BG_WIN_ACTIVE_ICON_ZOOM",
        "@GHC_SL_FG_WIN_ACTIVE_ICON_ZOOM",
        "@GHC_SYM_WIN_ZOOM",
    );
    assert_contains(
        &raw_item(&fixture, "beta:alert", "window-status-current-format"),
        &active_style,
        "active zoom swaps colors with reverse",
    );

    fixture.server.run(["select-window", "-t", "beta:main"]);
    assert_eq!(
        fixture.format("beta:alert", "#{window_last_flag}"),
        "1",
        "zoomed window is last"
    );
    let last_style = decorator_style(
        &fixture,
        "beta:alert",
        "@GHC_SL_BG_WIN_LAST_ICON_ZOOM",
        "@GHC_SL_FG_WIN_LAST_ICON_ZOOM",
        "@GHC_SYM_WIN_ZOOM",
    );
    assert_contains(
        &raw_item(&fixture, "beta:alert", "window-status-format"),
        &last_style,
        "last-window zoom swaps colors with reverse",
    );
}
