/*!
 * A non-empty standard render folds its guarded status refresh into the final
 * commit queue, avoiding a third tmux process. The guard refreshes only when the
 * command context has a client; a failed folded queue falls back to the separate
 * refresh.
 */

use crate::common::{BoundedCommand, ControlClient, assert_success, outside_tmux};
use crate::support::{
    Lifecycle, LoaderHome, REFRESH_PROXY, ScriptedTmux, loaded_lifecycle,
    loaded_lifecycle_with_clients, wait_for_clients,
};

/// Evaluates the renderer's refresh predicate in the lifecycle pane's command context.
fn refresh_guard(lifecycle: &Lifecycle) -> String {
    let output = outside_tmux("tmux")
        .args([
            "if-shell",
            "-F",
            "#{!=:#{client_name},}",
            "set -g @GHC_TEST_REFRESH_CONTEXT true",
            "set -g @GHC_TEST_REFRESH_CONTEXT false",
        ])
        .env("TMUX", &lifecycle.tmux_env)
        .env("TMUX_PANE", &lifecycle.pane)
        .bounded_output();
    assert!(output.status.success(), "the refresh guard did not run");
    lifecycle
        .server
        .run(["show", "-gqv", "@GHC_TEST_REFRESH_CONTEXT"])
}

/// A standard `apply client-resized` through the logging proxy, with the loader HOME.
fn standard_render(
    lifecycle: &Lifecycle,
    home: &LoaderHome,
    proxy: &ScriptedTmux,
    pane: Option<&str>,
    env: &[(&str, &str)],
) {
    let mut render = lifecycle.renderer();
    proxy
        .route(&mut render)
        .args(["apply", "client-resized"])
        .env("HOME", home.path())
        .envs(env.iter().copied());
    if let Some(pane) = pane {
        render.env("TMUX_PANE", pane);
    }
    let output = render.bounded_output();
    assert_success(&output, "the standard render");
}

fn assert_refresh_folded(proxy: &ScriptedTmux, context: &str) {
    let calls = proxy.calls();
    assert_eq!(
        calls.len(),
        2,
        "{context} standard render used {} tmux calls instead of 2: {calls:#?}",
        calls.len()
    );
    assert!(
        calls
            .iter()
            .any(|call| call.contains("client_name") && call.contains("refresh-client")),
        "{context} standard render did not fold the guarded refresh: {calls:#?}"
    );
}

#[test]
fn the_refresh_guard_needs_a_client_in_the_command_context() {
    /*
     * Real control-mode clients make tmux evaluate the same predicate with one and
     * then two attached client contexts.
     */
    let lifecycle = Lifecycle::new("refresh-guard");
    assert_eq!(
        refresh_guard(&lifecycle),
        "false",
        "detached refresh context guard"
    );
    let _first = ControlClient::attach(&lifecycle.server, "lifecycle");
    wait_for_clients(&lifecycle.server, 1);
    assert_eq!(
        refresh_guard(&lifecycle),
        "true",
        "one-client refresh context guard"
    );
    let _second = ControlClient::attach(&lifecycle.server, "lifecycle");
    wait_for_clients(&lifecycle.server, 2);
    assert_eq!(
        refresh_guard(&lifecycle),
        "true",
        "two-client refresh context guard"
    );
}

#[test]
fn a_detached_render_folds_its_skipped_refresh_into_the_commit_queue() {
    /*
     * Without an attached client, the context guard must skip refresh while the
     * mutation and applied marker still complete in the folded queue.
     */
    let (lifecycle, home) = loaded_lifecycle("refresh-detached");
    let proxy = ScriptedTmux::install(&lifecycle.workspace, "refresh", REFRESH_PROXY);
    lifecycle.active_status02(49);
    lifecycle.set_options(&[("-g", "status-left", "STALE-LEFT")]);
    standard_render(&lifecycle, &home, &proxy, None, &[]);
    assert_refresh_folded(&proxy, "detached");
    assert_ne!(
        lifecycle.server.run(["show", "-gqv", "status-left"]),
        "STALE-LEFT",
        "the detached standard render did not commit"
    );
}

#[test]
fn an_attached_render_folds_its_refresh_into_the_commit_queue() {
    let (lifecycle, home, _client) = loaded_lifecycle_with_clients("refresh-attached", 1);
    let proxy = ScriptedTmux::install(&lifecycle.workspace, "refresh", REFRESH_PROXY);
    lifecycle.active_status02(49);
    wait_for_clients(&lifecycle.server, 1);
    lifecycle.set_options(&[("-g", "status-left", "STALE-ATTACHED-LEFT")]);
    standard_render(&lifecycle, &home, &proxy, Some(&lifecycle.pane), &[]);
    assert_refresh_folded(&proxy, "attached");
    assert_ne!(
        lifecycle.server.run(["show", "-gqv", "status-left"]),
        "STALE-ATTACHED-LEFT",
        "the attached standard render did not commit"
    );
}

#[test]
fn a_failed_commit_queue_falls_back_to_a_separate_refresh() {
    /*
     * If the final folded queue fails, the standard path retains its existing
     * per-command retry and follows it with the original best-effort refresh.
     */
    let (lifecycle, home, _clients) = loaded_lifecycle_with_clients("refresh-fallback", 2);
    let proxy = ScriptedTmux::install(&lifecycle.workspace, "refresh", REFRESH_PROXY);
    lifecycle.active_status02(49);
    wait_for_clients(&lifecycle.server, 2);
    lifecycle.set_options(&[("-g", "status-left", "STALE-LEFT-AGAIN")]);
    let failed_once = proxy.file("failed-once").display().to_string();
    standard_render(
        &lifecycle,
        &home,
        &proxy,
        None,
        &[("GHC_TMUX_FAIL_FOLDED_ONCE", &failed_once)],
    );
    assert_ne!(
        lifecycle.server.run(["show", "-gqv", "status-left"]),
        "STALE-LEFT-AGAIN",
        "the standard render did not recover from a folded commit failure"
    );
    let calls = proxy.calls();
    assert!(
        calls
            .iter()
            .any(|call| call.contains("refresh-client") && !call.contains("client_name")),
        "the folded commit fallback omitted the separate refresh: {calls:#?}"
    );
}
