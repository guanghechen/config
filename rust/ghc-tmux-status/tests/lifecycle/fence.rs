/*!
 * The loader fences lifecycle before it changes formats: ACTIVE is the first
 * mutation, GEN fences task commits and RENDER_REV fences ordinary hook commits.
 * A standard apply still in flight when the fence lands must not commit over it.
 */

use std::process::Stdio;

use crate::common::{assert_success, bounded_wait_with_output};
use crate::support::{DELAY_FIRST_CALL, HOLD_FIRST_RESULT, Lifecycle, ScriptedTmux, wait_for_file};

/**
 * Fences lifecycle and installs status01, as the loader does on its way to status01.
 * One queue, like the loader's fence: an apply in flight sees all of it or none.
 */
fn fence_to_status01(lifecycle: &Lifecycle, generation: u32) {
    let fence = format!(
        "set -g @GHC_SL_MODE 01 ; set -s @GHC_SL_SCHED_ACTIVE 0 ; \
         set -s @GHC_SL_SCHED_GEN {generation} ; set -s @GHC_SL_RENDER_REV fenced:{generation} ; \
         set -g status-left STATUS01-LEFT ; set -g status-right STATUS01-RIGHT ; \
         set -g status-interval 20"
    );
    lifecycle.server.run(fence.split_whitespace());
}

fn assert_status01_unchanged(lifecycle: &Lifecycle) {
    assert_eq!(
        lifecycle.state("#{@GHC_SL_MODE}\t#{status-left}\t#{status-right}\t#{status-interval}"),
        "01\tSTATUS01-LEFT\tSTATUS01-RIGHT\t20",
        "a stale renderer escaped the lifecycle fence"
    );
}

/// Starts `apply client-resized` through `proxy`, fences once its first call is held, and lets it finish.
fn apply_across_fence(lifecycle: &Lifecycle, proxy: &ScriptedTmux, fence_generation: u32) {
    let mut apply = lifecycle.renderer();
    proxy
        .route(&mut apply)
        .args(["apply", "client-resized"])
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    let apply = apply.spawn().expect("spawn apply");
    wait_for_file(&proxy.file("first-ready"));
    fence_to_status01(lifecycle, fence_generation);
    let output = bounded_wait_with_output(apply, "the apply");
    assert_success(&output, "the fenced apply");
}

#[test]
fn an_apply_that_read_status02_does_not_commit_after_the_fence() {
    /*
     * A standard apply that already captured status02 must not commit after the
     * loader fences lifecycle and installs status01.
     */
    let lifecycle = Lifecycle::new("fence-after-read");
    let proxy = ScriptedTmux::install(&lifecycle.workspace, "after", HOLD_FIRST_RESULT);
    lifecycle.active_status02(41);
    apply_across_fence(&lifecycle, &proxy, 42);
    assert_status01_unchanged(&lifecycle);
}

#[test]
fn a_hook_reaching_tmux_after_the_fence_cannot_replace_the_render_revision() {
    /*
     * A hook process that was spawned earlier but reaches tmux only after the fence
     * must be rejected before it can replace @GHC_SL_RENDER_REV.
     */
    let lifecycle = Lifecycle::new("fence-before-read");
    let proxy = ScriptedTmux::install(&lifecycle.workspace, "before", DELAY_FIRST_CALL);
    lifecycle.active_status02(43);
    apply_across_fence(&lifecycle, &proxy, 44);
    assert_status01_unchanged(&lifecycle);
}
