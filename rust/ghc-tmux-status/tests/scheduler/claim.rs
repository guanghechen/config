/*!
 * Heartbeat claims: exactly one claim among concurrent ticks, leases that block or
 * recover, safe repair of malformed state, generation restarts, the inactive fence,
 * and commits that redraw without refreshing clients. Claims rely on tmux CAS
 * semantics across client timeouts, checked here as well.
 */

use crate::common::{BoundedCommand, bounded_wait_with_output, wait_for_value};
use crate::support::{ACTIVE, GENERATION, HEARTBEAT, TickFixture, assert_state, unix_now};

/// Ticks at generation 42 in status01, where claims carry no status02 render.
fn claim_fixture(name: &str) -> TickFixture {
    let tick = TickFixture::new(name);
    tick.set(GENERATION, "42");
    tick.server.run(["set", "-g", "@GHC_SL_MODE", "01"]);
    tick
}

fn run_tick(tick: &TickFixture) {
    let status = tick.tick().bounded_status();
    assert!(status.success(), "the tick failed: {status:?}");
}

#[test]
fn concurrent_ticks_claim_a_heartbeat_once() {
    let tick = claim_fixture("claim-concurrent");
    let ticks: Vec<_> = (0..20)
        .map(|_| {
            tick.tick()
                .stdout(std::process::Stdio::piped())
                .stderr(std::process::Stdio::piped())
                .spawn()
                .expect("spawn tick")
        })
        .collect();
    let noise: String = ticks
        .into_iter()
        .map(|child| bounded_wait_with_output(child, "a concurrent tick"))
        .map(|output| {
            String::from_utf8_lossy(&output.stdout).into_owned()
                + &String::from_utf8_lossy(&output.stderr)
        })
        .collect();
    assert!(
        noise.is_empty(),
        "a concurrent scheduler tick emitted output: {noise}"
    );
    let heartbeat = tick.get(HEARTBEAT);
    assert_state(&heartbeat, "42:1:", "expected exactly one heartbeat claim");
    let outcome = tick
        .server
        .run(["show", "-gqv", "@GHC_SL_HEARTBEAT_LAST_EXEC_OUTCOME"]);
    assert!(
        outcome.ends_with("\t42\t1\tcomplete\tknown\tok"),
        "missing heartbeat completion outcome: {outcome:?}"
    );

    run_tick(&tick);
    assert_eq!(
        tick.get(HEARTBEAT),
        heartbeat,
        "a not-due tick advanced heartbeat state"
    );
}

#[test]
fn an_active_lease_blocks_a_claim() {
    let tick = claim_fixture("claim-active-lease");
    let lease = format!("42:7:0:{}", unix_now() + 5);
    tick.set(HEARTBEAT, &lease);
    run_tick(&tick);
    assert_eq!(
        tick.get(HEARTBEAT),
        lease,
        "an active lease did not block a claim"
    );
}

#[test]
fn an_expired_crash_lease_recovers_exactly_once() {
    // A renderer crashed after its claim: the lease holds until it expires, then the next tick advances once.
    let tick = claim_fixture("claim-expired-lease");
    tick.set(HEARTBEAT, &format!("42:7:0:{}", unix_now() - 1));
    run_tick(&tick);
    assert_state(
        &tick.get(HEARTBEAT),
        "42:8:",
        "an expired crash lease did not recover exactly once",
    );
}

#[test]
fn malformed_heartbeat_state_is_repaired_safely() {
    let tick = claim_fixture("claim-malformed");
    tick.set(HEARTBEAT, "bad#,}");
    run_tick(&tick);
    assert_state(
        &tick.get(HEARTBEAT),
        "42:1:",
        "malformed state was not repaired safely",
    );
}

#[test]
fn a_generation_change_restarts_the_sequence() {
    let tick = claim_fixture("claim-new-generation");
    tick.set(HEARTBEAT, "42:1:9999999999:0");
    tick.set(GENERATION, "43");
    run_tick(&tick);
    assert_state(
        &tick.get(HEARTBEAT),
        "43:1:",
        "a generation change did not restart the sequence",
    );
}

#[test]
fn an_inactive_fence_blocks_scheduler_mutation() {
    // The heartbeat is due, so only the fence keeps the tick from claiming it.
    let tick = claim_fixture("claim-inactive-fence");
    tick.set(GENERATION, "43");
    tick.set(HEARTBEAT, "43:1:0:0");
    tick.set(ACTIVE, "0");
    run_tick(&tick);
    assert_eq!(
        tick.get(HEARTBEAT),
        "43:1:0:0",
        "an inactive fence allowed a scheduler mutation"
    );
}

#[test]
fn a_retried_claim_skips_a_mutation_committed_before_a_client_timeout() {
    /*
     * The adapter timeout boundary: the server commits the witness, then the client
     * times out while a blocking command keeps its queue open. A retry with the old
     * witness must skip rather than duplicate the mutation.
     */
    let tick = TickFixture::new("claim-timeout-retry");
    tick.set("@GHC_TEST_CAS", "old");
    // The blocking command outlasts the check, so the client is still waiting once the server commits.
    let mut client = tick
        .server
        .command()
        .args([
            "if-shell",
            "-F",
            "#{==:#{@GHC_TEST_CAS},old}",
            "set -s @GHC_TEST_CAS claimed ; run-shell 'sleep 5' ; display-message -p CLAIMED",
            "display-message -p SKIPPED",
        ])
        .stdin(std::process::Stdio::null())
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .spawn()
        .expect("spawn claiming client");
    wait_for_value(
        "the server to commit the claim",
        "claimed".to_string(),
        || tick.get("@GHC_TEST_CAS"),
    );
    let finished = client.try_wait().expect("poll claiming client");
    let _ = client.kill();
    let _ = client.wait();
    assert!(
        finished.is_none(),
        "expected a client timeout after the server commit"
    );
    assert_eq!(
        tick.get("@GHC_TEST_CAS"),
        "claimed",
        "the server did not retain the ambiguous committed mutation"
    );
    let retry = tick.server.run([
        "if-shell",
        "-F",
        "#{==:#{@GHC_TEST_CAS},old}",
        "set -s @GHC_TEST_CAS duplicate ; display-message -p CLAIMED",
        "display-message -p SKIPPED",
    ]);
    assert_eq!(
        retry, "SKIPPED",
        "the ambiguous mutation retry was not deduplicated"
    );
}

#[test]
fn a_committing_heartbeat_does_not_refresh_clients() {
    /*
     * Its `set` commands already redraw clients, while refresh-client restarts #()
     * jobs and SIGTERMs the driver that owns this tick.
     */
    let tick = TickFixture::new("claim-commit-refresh");
    tick.set(GENERATION, "43");
    tick.set(HEARTBEAT, "43:20:0:0");
    tick.server.run(["set", "-g", "@GHC_SL_MODE", "02"]);
    tick.server.run(["set", "-g", "status-interval", "20"]);
    let status = tick.proxied_tick().bounded_status();
    assert!(status.success(), "the committing tick failed: {status:?}");
    assert_state(
        &tick.get(HEARTBEAT),
        "43:21:",
        "the committing heartbeat did not complete",
    );
    assert_eq!(
        tick.server.run(["show", "-gqv", "status-interval"]),
        "1",
        "the committing heartbeat did not publish its render"
    );
    let calls = tick.proxy.calls();
    assert!(
        !calls.iter().any(|call| call.contains("refresh-client")),
        "the scheduler commit refreshed clients: {calls:#?}"
    );
}
