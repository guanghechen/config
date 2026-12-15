/*!
 * A scheduler tick owns the session-state publication when the driver hands it a
 * versioned request. It attempts the publication exactly once: inside the first
 * mutation queue it executes, or on its own when no queue carried it.
 */

use std::process::{Output, Stdio};

use crate::common::{BoundedCommand, assert_success, text};
use crate::support::{
    ACTIVE, HEARTBEAT, METRIC, SESSION_STATES, TickFixture, assert_state, snapshot,
};

const ACK: &str = "__GHC_SESSION_STATES_V2_TAKEN__";
/**
 * A publication leads its tmux call with the delayed expiry. Failure outcomes may
 * quote it, but never at the start of a call.
 */
const PUBLICATION: &str = "run-shell -bC -d 12 ";

/// Ticks in status02 that carry a valid publication request.
struct OwnedTick {
    fixture: TickFixture,
    prefix: String,
}

impl OwnedTick {
    fn new(name: &str) -> Self {
        let fixture = TickFixture::new(name);
        fixture.server.run(["set", "-g", "@GHC_SL_MODE", "02"]);
        let prefix = format!("314:5120:{}:", fixture.now);
        Self { fixture, prefix }
    }

    fn snapshot(&self, metric: &str, heartbeat: &str) -> String {
        snapshot("777", metric, heartbeat)
    }

    fn nothing_due(&self) -> String {
        self.snapshot(
            self.fixture.metric_not_due(),
            self.fixture.heartbeat_not_due(),
        )
    }

    /// Runs an owned tick through the recording proxy; `env` overrides its request.
    fn run(&self, snapshot: &str, env: &[(&str, &str)]) -> Output {
        self.fixture.proxy.clear();
        self.fixture
            .proxied_tick()
            .env("GHC_TMUX_STATUS_SCHEDULER_SNAPSHOT", snapshot)
            .env("GHC_TMUX_STATUS_SESSION_STATES_PREFIX_V2", &self.prefix)
            .env("GHC_TMUX_STATUS_SESSION_STATE_TTL_SECONDS", "12")
            .envs(env.iter().copied())
            .bounded_output()
    }

    fn mark_stale(&self) {
        self.fixture.set(SESSION_STATES, "stale");
    }

    fn assert_one_publication(&self, value: &str, context: &str) {
        let publications = self.fixture.proxy.calls_with(PUBLICATION).len();
        let states = self.fixture.get(SESSION_STATES);
        assert!(
            publications == 1 && states == value,
            "{context}: expected one publication of {value:?}, saw {publications} leaving {states:?}; calls: {:#?}",
            self.fixture.proxy.calls()
        );
    }
}

#[test]
fn a_not_due_owned_tick_only_publishes() {
    let tick = OwnedTick::new("owned-not-due");
    tick.mark_stale();
    let output = tick.run(&tick.nothing_due(), &[]);
    assert_success(&output, "a not-due owned tick");
    tick.assert_one_publication(&tick.prefix, "a not-due owned tick");
    assert_eq!(
        text(&output.stdout),
        ACK,
        "the owned tick did not acknowledge its publication"
    );
    assert_eq!(
        tick.fixture.proxy.calls().len(),
        1,
        "a not-due owned tick issued more than its publication"
    );
}

#[test]
fn a_malformed_publication_request_is_not_owned() {
    // No acknowledgement, no publication, and the tick still succeeds.
    let tick = OwnedTick::new("owned-malformed-request");
    let output = tick.run(
        &tick.nothing_due(),
        &[("GHC_TMUX_STATUS_SESSION_STATES_PREFIX_V2", "bad")],
    );
    assert_success(&output, "a tick with a malformed request");
    assert!(
        tick.fixture.proxy.calls().is_empty() && output.stdout.is_empty(),
        "an unowned publication request was acknowledged or published"
    );
}

#[test]
fn an_unwritable_acknowledgement_forfeits_the_tick() {
    // A pipe whose reader is already closed makes writing the acknowledgement fail with EPIPE.
    let tick = OwnedTick::new("owned-unwritable-ack");
    let (reader, writer) = std::io::pipe().expect("create pipe");
    drop(reader);
    let status = tick
        .fixture
        .proxied_tick()
        .env("GHC_TMUX_STATUS_SESSION_STATES_PREFIX_V2", &tick.prefix)
        .env("GHC_TMUX_STATUS_SESSION_STATE_TTL_SECONDS", "12")
        .stdout(writer)
        .stderr(Stdio::null())
        .bounded_status();
    assert!(
        !status.success(),
        "an unwritable acknowledgement reported success"
    );
    let calls = tick.fixture.proxy.calls();
    assert!(
        calls.is_empty(),
        "an unwritable acknowledgement still reached tmux: {calls:#?}"
    );
}

#[test]
#[cfg_attr(
    not(target_os = "macos"),
    ignore = "metrics sampling exists only on macOS"
)]
fn a_due_metrics_tick_commits_once_with_its_publication() {
    /*
     * Every option write redraws all clients, so metrics write no claim: a due tick
     * reads its inputs without mutating anything, then commits observed -> completed
     * in its only write queue, which also carries the publication.
     */
    let tick = OwnedTick::new("owned-due-metrics");
    let metric_due = "777:9:0:0";
    tick.fixture.set(METRIC, metric_due);
    tick.mark_stale();
    let output = tick.run(
        &tick.snapshot(metric_due, tick.fixture.heartbeat_not_due()),
        &[],
    );
    assert_success(&output, "a due metrics tick");
    tick.assert_one_publication(&tick.prefix, "a due metrics tick");
    let calls = tick.fixture.proxy.calls();
    let writes = calls
        .iter()
        .filter(|call| call.contains("\"set\"") || call.contains("set-option"))
        .count();
    let completes_with_publication = tick
        .fixture
        .proxy
        .calls_with(PUBLICATION)
        .iter()
        .any(|call| call.contains("@GHC_SL_METRIC_LAST_COMPLETE"));
    assert!(
        writes == 1 && completes_with_publication,
        "a due metrics tick did not commit once with its publication: {calls:#?}"
    );
    assert_state(
        &tick.fixture.get(METRIC),
        "777:10:",
        "a due metrics tick did not complete without a lease",
    );
}

#[test]
fn a_due_heartbeat_claim_carries_the_publication() {
    // A due claim carries the publication ahead of its guard, in the same queue.
    let tick = OwnedTick::new("owned-due-heartbeat");
    let heartbeat_due = "777:11:0:0";
    tick.fixture.set(HEARTBEAT, heartbeat_due);
    tick.mark_stale();
    let due = tick.snapshot(tick.fixture.metric_not_due(), heartbeat_due);
    assert_success(&tick.run(&due, &[]), "a due heartbeat tick");
    tick.assert_one_publication(&tick.prefix, "a due heartbeat tick");
    assert!(
        tick.fixture
            .proxy
            .calls_with(PUBLICATION)
            .iter()
            .any(|call| call.contains("@GHC_SL_HEARTBEAT_LAST_ATTEMPT")),
        "the publication did not share the heartbeat claim queue: {:#?}",
        tick.fixture.proxy.calls()
    );
    let after_publish = tick.fixture.get(HEARTBEAT);
    assert_state(
        &after_publish,
        "777:12:",
        "the due heartbeat did not complete after publishing",
    );

    // The same witness is now stale: it skips the claim, but the publication outside its guard runs.
    tick.mark_stale();
    assert_success(&tick.run(&due, &[]), "a tick with a stale witness");
    tick.assert_one_publication(&tick.prefix, "a skipped heartbeat claim");
    assert_eq!(
        tick.fixture.get(HEARTBEAT),
        after_publish,
        "a stale witness overwrote heartbeat state"
    );
}

#[test]
fn a_failed_live_read_still_publishes() {
    // The tick keeps its error after attempting the publication.
    let tick = OwnedTick::new("owned-failed-read");
    tick.mark_stale();
    let output = tick.run("invalid", &[("GHC_TMUX_FAIL_MATCH", "@GHC_SL_SCHED_GEN")]);
    assert!(
        !output.status.success(),
        "a failed scheduler snapshot read reported success"
    );
    tick.assert_one_publication(&tick.prefix, "a failed snapshot read");
}

#[test]
fn an_inactive_lifecycle_still_publishes_an_empty_sample() {
    // An inactive lifecycle exits before any task, yet still publishes, clearing samples.
    let tick = OwnedTick::new("owned-inactive");
    tick.fixture.set(ACTIVE, "0");
    tick.mark_stale();
    assert_success(&tick.run("", &[]), "an inactive owned tick");
    tick.assert_one_publication("", "an inactive owned tick");
}

#[test]
fn a_claim_queue_failing_before_tmux_still_consumes_its_attempt() {
    // The attempt is not repeated even though nothing was committed.
    let tick = OwnedTick::new("owned-failed-claim");
    let heartbeat_due = "777:11:0:0";
    tick.fixture.set(HEARTBEAT, heartbeat_due);
    tick.mark_stale();
    let output = tick.run(
        &tick.snapshot(tick.fixture.metric_not_due(), heartbeat_due),
        &[("GHC_TMUX_FAIL_MATCH", "@GHC_SL_HEARTBEAT_LAST_ATTEMPT")],
    );
    assert!(
        !output.status.success(),
        "a failed heartbeat claim reported success"
    );
    tick.assert_one_publication("stale", "a failed claim queue");
}
