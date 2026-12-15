/*!
 * A row layout commit must not overwrite a status off that lands while it runs.
 * The proxy changes status only after returning the old ON snapshot; local off
 * policy and global off inheritance both survive either row layout.
 */

use crate::common::{BoundedCommand, assert_success};
use crate::support::{Lifecycle, REFRESH_PROXY, ScriptedTmux, loaded_lifecycle_with_clients};

#[derive(Clone, Copy)]
enum OffScope {
    /// `status off` on the session itself.
    Local,
    /// `status off` globally, inherited by the session.
    Global,
}

impl OffScope {
    fn name(self) -> &'static str {
        match self {
            OffScope::Local => "local",
            OffScope::Global => "global",
        }
    }
}

fn assert_concurrent_status_off_survives(name: &str, scope: OffScope, rows: &str) {
    let (lifecycle, _home, _clients) = loaded_lifecycle_with_clients(name, 2);
    let proxy = ScriptedTmux::install(&lifecycle.workspace, "refresh", REFRESH_PROXY);
    lifecycle.active_status02(49);
    let pane = lifecycle.pane.as_str();
    lifecycle.set_options(&[("-g", "@GHC_SL_ROWS", rows), ("-g", "status", "on")]);
    lifecycle.server.run(["set", "-u", "-t", pane, "status"]);
    lifecycle
        .server
        .run(["set", "-t", pane, "@GHC_SL_LAYOUT", "stale"]);

    let off_snapshot = proxy.file("off-snapshot").display().to_string();
    let mut render = lifecycle.renderer();
    proxy
        .route(&mut render)
        .args(["apply", "client-resized"])
        .env("TMUX_PANE", pane)
        .env("GHC_TMUX_STATUS_OFF_SCOPE", scope.name())
        .env("GHC_TMUX_STATUS_OFF_TARGET", pane)
        .env("GHC_TMUX_STATUS_OFF_AFTER_SNAPSHOT", &off_snapshot);
    assert_render_succeeds(render.bounded_output());
    assert_eq!(
        lifecycle.state("#{status}"),
        "off",
        "row layout {rows} overwrote a concurrent {} status off; tmux calls: {:#?}",
        scope.name(),
        proxy.calls()
    );

    if let OffScope::Global = scope {
        assert_eq!(
            lifecycle.server.run(["show", "-qv", "-t", pane, "status"]),
            "",
            "row layout {rows} turned inherited off into a local override"
        );
        assert_recovers_after_global_status_on(&lifecycle, rows);
    }
}

fn assert_recovers_after_global_status_on(lifecycle: &Lifecycle, rows: &str) {
    lifecycle.set_options(&[("-g", "status", "on")]);
    let output = lifecycle
        .renderer()
        .env("TMUX_PANE", &lifecycle.pane)
        .args(["apply", "client-resized"])
        .bounded_output();
    assert_render_succeeds(output);
    let expected = if rows == "1" { "on" } else { "2" };
    assert_eq!(
        lifecycle.state("#{status}"),
        expected,
        "row layout {rows} did not recover after global status on"
    );
}

fn assert_render_succeeds(output: std::process::Output) {
    assert_success(&output, "the render");
}

#[test]
fn a_local_status_off_survives_a_one_row_layout() {
    assert_concurrent_status_off_survives("status-off-local-1", OffScope::Local, "1");
}

#[test]
fn a_local_status_off_survives_a_two_row_layout() {
    assert_concurrent_status_off_survives("status-off-local-2", OffScope::Local, "2");
}

#[test]
fn an_inherited_status_off_survives_a_one_row_layout() {
    assert_concurrent_status_off_survives("status-off-global-1", OffScope::Global, "1");
}

#[test]
fn an_inherited_status_off_survives_a_two_row_layout() {
    assert_concurrent_status_off_survives("status-off-global-2", OffScope::Global, "2");
}
