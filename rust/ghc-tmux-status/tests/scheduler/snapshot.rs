/*!
 * The driver transports its atomic scheduler snapshot to the renderer. A valid one
 * spares the renderer a second tmux read; tmux stays authoritative through the
 * exact-state guards, and anything malformed falls back to a live read.
 */

use crate::common::BoundedCommand;
use crate::support::{TickFixture, snapshot};

#[test]
fn a_valid_not_due_snapshot_needs_no_tmux_query() {
    let tick = TickFixture::new("snapshot-not-due");
    let transported = snapshot("777", tick.metric_not_due(), tick.heartbeat_not_due());
    let status = tick
        .proxied_tick()
        .env("GHC_TMUX_STATUS_SCHEDULER_SNAPSHOT", transported)
        .bounded_status();
    assert!(status.success(), "the tick failed: {status:?}");
    let calls = tick.proxy.calls();
    assert!(
        calls.is_empty(),
        "a preloaded not-due scheduler snapshot queried tmux: {calls:#?}"
    );
}

#[test]
fn a_stale_due_witness_cannot_overwrite_newer_state() {
    // A preloaded due witness may race another scheduler; the exact state guard skips.
    let tick = TickFixture::new("snapshot-stale-witness");
    let before = tick.scheduler_state();
    let status = tick
        .tick()
        .env(
            "GHC_TMUX_STATUS_SCHEDULER_SNAPSHOT",
            snapshot("777", tick.metric_not_due(), "777:10:0:0"),
        )
        .bounded_status();
    assert!(status.success(), "the tick failed: {status:?}");
    assert_eq!(
        tick.scheduler_state(),
        before,
        "a stale preloaded snapshot overwrote authoritative state"
    );
}

#[test]
fn an_invalid_snapshot_falls_back_to_a_live_read() {
    // This keeps new renderers compatible with old drivers and keeps exact repair.
    let tick = TickFixture::new("snapshot-invalid");
    let status = tick
        .proxied_tick()
        .env("GHC_TMUX_STATUS_SCHEDULER_SNAPSHOT", "invalid")
        .bounded_status();
    assert!(status.success(), "the tick failed: {status:?}");
    assert!(
        !tick.proxy.calls().is_empty(),
        "an invalid transported snapshot did not fall back to tmux"
    );
}
