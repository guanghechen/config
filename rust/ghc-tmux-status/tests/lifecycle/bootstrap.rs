/*!
 * `apply theme-loaded <generation>` is the loader's bootstrap render. It carries
 * the generation its loader fenced, retries a commit that loses its render
 * revision, and is the sole bootstrap writer while lifecycle is inactive.
 */

use std::process::{Child, Stdio};

use crate::common::{BoundedCommand, assert_success, bounded_wait_with_output};
use crate::support::{
    DELAY_FIRST_CALL, DRIVER, HOLD_FIRST_RESULT, Lifecycle, ScriptedTmux, wait_for_file,
};

/// Starts the bootstrap for `generation` with its tmux calls routed through `proxy`.
fn spawn_bootstrap(lifecycle: &Lifecycle, proxy: &ScriptedTmux, generation: &str) -> Child {
    let mut bootstrap = lifecycle.renderer();
    proxy
        .route(&mut bootstrap)
        .args(["apply", "theme-loaded", generation])
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    bootstrap.spawn().expect("spawn bootstrap")
}

#[test]
fn a_stale_bootstrap_keeps_its_loaders_generation() {
    /*
     * A stale theme bootstrap must retain the generation passed by its loader. It
     * may not adopt a newer fallback generation merely because lifecycle is inactive.
     */
    let lifecycle = Lifecycle::new("bootstrap-stale");
    let proxy = ScriptedTmux::install(&lifecycle.workspace, "before", DELAY_FIRST_CALL);
    lifecycle.fenced_status02(45);
    let bootstrap = spawn_bootstrap(&lifecycle, &proxy, "45");
    wait_for_file(&proxy.file("first-ready"));
    /*
     * A newer loader fences generation 46 and falls back to status01, in one queue
     * as load-theme.sh writes it.
     */
    lifecycle.server.run(
        "set -s @GHC_SL_SCHED_ACTIVE 0 ; set -s @GHC_SL_SCHED_GEN 46 ; \
         set -s @GHC_SL_RENDER_REV fenced:46 ; set -g status-left STATUS01-LEFT ; \
         set -g status-right STATUS01-RIGHT ; set -g status-interval 20"
            .split_whitespace(),
    );
    let output = bounded_wait_with_output(bootstrap, "the bootstrap");
    assert!(
        !output.status.success(),
        "the stale theme bootstrap unexpectedly succeeded"
    );
    assert_eq!(
        lifecycle.state(
            "#{@GHC_SL_MODE}\t#{@GHC_SL_SCHED_ACTIVE}\t#{@GHC_SL_SCHED_GEN}\t\
             #{status-left}\t#{status-right}\t#{status-interval}"
        ),
        "02\t0\t46\tSTATUS01-LEFT\tSTATUS01-RIGHT\t20",
        "a stale bootstrap escaped the lifecycle generation"
    );
}

#[test]
fn a_current_bootstrap_retries_after_losing_its_render_revision() {
    /*
     * A current-generation bootstrap whose render revision loses after snapshot must
     * observe Skipped, retry from a fresh snapshot, and converge before activation.
     */
    let lifecycle = Lifecycle::new("bootstrap-retry");
    let proxy = ScriptedTmux::install(&lifecycle.workspace, "after", HOLD_FIRST_RESULT);
    lifecycle.fenced_status02(47);
    lifecycle.set_options(&[
        ("-g", "status-left", "#{E:@GHC_SL_STATUS02_LEFT}"),
        ("-g", "status-right", "#{E:@GHC_SL_STATUS02_RIGHT}"),
        ("-g", "status-interval", "20"),
    ]);
    let bootstrap = spawn_bootstrap(&lifecycle, &proxy, "47");
    wait_for_file(&proxy.file("first-ready"));
    lifecycle
        .server
        .run(["set", "-s", "@GHC_SL_RENDER_REV", "competing-bootstrap"]);
    let output = bounded_wait_with_output(bootstrap, "the bootstrap");
    assert_success(&output, "the retried bootstrap");
    let status_left = lifecycle.server.run(["show", "-gqv", "status-left"]);
    assert!(
        status_left.starts_with(DRIVER),
        "the bootstrap did not recover a skipped commit: {status_left}"
    );
    assert_eq!(
        lifecycle.server.run(["show", "-gqv", "status-interval"]),
        "1",
        "the bootstrap retry did not converge the status interval"
    );
}

#[test]
fn theme_loaded_bootstraps_while_lifecycle_is_inactive() {
    // theme-loaded is the sole bootstrap writer while lifecycle is inactive.
    let lifecycle = Lifecycle::new("bootstrap-inactive");
    lifecycle.fenced_status02(48);
    let output = lifecycle
        .renderer()
        .args(["apply", "theme-loaded", "48"])
        .bounded_output();
    assert_success(&output, "the bootstrap");
    let status_left = lifecycle.server.run(["show", "-gqv", "status-left"]);
    assert!(
        status_left.starts_with(DRIVER),
        "the bootstrap render did not install the scheduler driver: {status_left}"
    );
}
