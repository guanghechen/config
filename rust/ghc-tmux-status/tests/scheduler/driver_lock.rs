/*!
 * The driver's server-scoped lock: ownership published atomically through
 * link(2), recovery of dead owners under one server CAS lease shared by the
 * loader and normal recovery, and conservative retention of anything that may
 * still be owned or cannot be read.
 */

use std::fs;
use std::path::PathBuf;
use std::time::{Duration, SystemTime};

use crate::common::{
    BoundedCommand, read_text, real_tmux, signal, wait_for_value, wait_until, write_executable,
};
use crate::support::{
    ACTIVE, DriverFixture, GENERATION, RecordingTmux, assert_all_succeeded, read_lines,
    run_concurrently,
};

const RECOVERY_OWNER: &str = "@GHC_SL_LOCK_RECOVERY_OWNER";
/// A PID taken to be dead, as a crashed owner leaves behind.
const DEAD_PID: &str = "999999";

fn run(mut command: std::process::Command, context: &str) {
    let status = command.bounded_status();
    assert!(status.success(), "{context}: {status:?}");
}

#[test]
fn cleanup_keeps_a_lock_owned_by_an_orphaned_renderer() {
    /*
     * If the driver itself is SIGKILLed after publishing renderer ownership, loader
     * cleanup must preserve the lock until that orphaned renderer exits.
     */
    let driver = DriverFixture::new("lock-orphan");
    // The orphan outlives its driver, so it hangs only while the workspace exists.
    driver.set_renderer(
        r#"#!/bin/sh
printf '%s\n' "$$" >>"$GHC_TEST_DIR/orphan-renderers"
while [ -d "$GHC_TEST_DIR" ]; do sleep 0.1; done
"#,
    );
    driver.set(GENERATION, "47");
    driver.set(ACTIVE, "1");
    let mut orphaning = driver.driver().spawn().expect("spawn driver");
    let driver_pid = orphaning.id();
    let renderers = driver.file("orphan-renderers");
    wait_until("the renderer to start", || {
        !read_text(&renderers).is_empty()
    });
    let renderer_pid = read_lines(&renderers).pop().expect("renderer pid");
    wait_for_value(
        "the driver to publish the renderer's ownership",
        format!("{driver_pid}:{renderer_pid}"),
        || read_text(driver.lock()),
    );
    let candidate = PathBuf::from(format!(
        "{}.candidate.{driver_pid}",
        driver.lock().display()
    ));
    assert!(
        candidate.is_file(),
        "the driver did not retain its cleanup candidate"
    );

    let _ = orphaning.kill();
    let _ = orphaning.wait();
    let statuses = run_concurrently((0..20).map(|_| driver.recover()));
    assert_all_succeeded(&statuses, "a concurrent recovery failed");
    assert!(
        driver.lock().is_file() && candidate.is_file() && read_lines(&renderers).len() == 1,
        "cleanup removed a lock still owned by an orphan renderer"
    );

    signal(&renderer_pid, "-TERM");
    wait_until("the orphan renderer to exit", || {
        !signal(&renderer_pid, "-0")
    });
    run(driver.recover(), "the final recovery failed");
    assert!(
        !driver.lock().exists() && !candidate.exists(),
        "cleanup did not reclaim orphaned renderer lock artifacts"
    );
}

#[test]
fn losing_the_link_race_to_a_live_owner_starts_no_renderer() {
    /*
     * A contender can observe no lock and still lose the atomic link race. Its
     * post-acquire check must recognize the newly published live owner without
     * entering the recovery lease or launching another renderer.
     */
    let driver = DriverFixture::new("lock-link-race");
    let proxy = RecordingTmux::new(&driver.workspace, "race-bin");
    let live_owner = std::process::id();
    // link(2) fails because this live process published the lock just before it.
    write_executable(
        &proxy.bin().join("link"),
        &format!("#!/bin/sh\nprintf '%s\\n' '{live_owner}' >\"$2\"\nexit 1\n"),
    );
    driver.set_renderer(
        r#"#!/bin/sh
: >"$GHC_TEST_DIR/post-acquire-renderer-ran"
"#,
    );
    driver.set(GENERATION, "471");
    driver.set(ACTIVE, "1");
    let mut contender = driver.driver();
    proxy.apply(&mut contender);
    run(contender, "the contending driver failed");

    let calls = proxy.calls();
    assert!(
        calls.is_empty(),
        "the post-acquire live owner race entered tmux recovery: {calls:#?}"
    );
    assert!(
        !driver.file("post-acquire-renderer-ran").exists(),
        "the post-acquire live owner race launched a duplicate renderer"
    );
    assert_eq!(
        read_text(driver.lock()),
        live_owner.to_string(),
        "the post-acquire live owner race did not preserve the published owner"
    );
}

#[test]
fn stale_lock_recovery_never_overlaps_renderers() {
    // Stale recovery elects one reclaimer; concurrent status jobs never overlap renderers.
    let driver = DriverFixture::new("lock-stale-recovery");
    driver.set_renderer(
        r#"#!/bin/sh
if ! mkdir "$GHC_TEST_DIR/stale-render-active" 2>/dev/null; then
  : >"$GHC_TEST_DIR/stale-render-overlap"
fi
printf '%s\n' "$$" >>"$GHC_TEST_DIR/stale-render-invocations"
sleep 0.3
rmdir "$GHC_TEST_DIR/stale-render-active" 2>/dev/null || true
"#,
    );
    fs::write(driver.lock(), format!("{DEAD_PID}\n")).expect("write stale lock");
    driver.set(GENERATION, "48");
    driver.set(ACTIVE, "1");
    let statuses = run_concurrently((0..20).map(|_| driver.driver()));
    assert_all_succeeded(&statuses, "a concurrent driver failed");
    assert!(
        !driver.file("stale-render-overlap").exists(),
        "stale lock recovery allowed overlapping renderers"
    );
    assert!(
        !read_text(&driver.file("stale-render-invocations")).is_empty(),
        "the stale scheduler lock was not recovered"
    );
}

#[test]
fn concurrent_recovery_reclaims_a_dead_lease_and_lock() {
    /*
     * Loader recovery and normal recovery share one server CAS lease. Concurrent
     * cleanup reclaims a dead lease and removes only a lock with dead owners.
     */
    let driver = DriverFixture::new("lock-dead-lease");
    fs::write(driver.lock(), format!("{DEAD_PID}\n")).expect("write stale lock");
    driver.set(RECOVERY_OWNER, DEAD_PID);
    let statuses = run_concurrently((0..20).map(|_| driver.recover()));
    assert_all_succeeded(&statuses, "a concurrent recovery failed");
    assert!(
        !driver.lock().exists(),
        "loader recovery did not remove dead scheduler lock state"
    );
    assert_eq!(
        driver.get(RECOVERY_OWNER),
        "",
        "the loader recovery lease was not released"
    );
}

#[test]
fn a_live_owner_blocks_cleanup_despite_a_dead_peer() {
    let driver = DriverFixture::new("lock-live-renderer");
    fs::write(
        driver.lock(),
        format!("{DEAD_PID}:{}\n", std::process::id()),
    )
    .expect("write lock");
    run(driver.recover(), "the recovery failed");
    assert!(
        driver.lock().is_file(),
        "loader recovery removed state owned by a live renderer"
    );
}

#[test]
fn an_expired_lock_with_a_recycled_live_owner_is_reclaimed() {
    /*
     * A lock unchanged past every bounded tick is stale even when its recorded owner
     * PID was recycled by a live process; the next driver must reclaim it and run.
     */
    let driver = DriverFixture::new("lock-expired-owner");
    driver.set_renderer(
        r#"#!/bin/sh
: >"$GHC_TEST_DIR/expired-owner-renderer-ran"
"#,
    );
    let live = std::process::id();
    fs::write(driver.lock(), format!("{live}:{live}\n")).expect("write lock");
    fs::File::options()
        .write(true)
        .open(driver.lock())
        .and_then(|lock| lock.set_modified(SystemTime::now() - Duration::from_secs(120)))
        .expect("age the lock");
    driver.set(GENERATION, "48");
    driver.set(ACTIVE, "1");
    run(driver.driver(), "the driver failed");
    assert!(
        driver.file("expired-owner-renderer-ran").exists() && !driver.lock().exists(),
        "an expired lock with a recycled live owner stalled the scheduler"
    );
}

#[test]
fn an_empty_lock_is_retained() {
    // Lock acquisition never publishes an empty owner: candidate content is written before link(2).
    let driver = DriverFixture::new("lock-empty");
    fs::write(driver.lock(), "").expect("write empty lock");
    run(driver.recover(), "the recovery failed");
    assert!(
        driver.lock().is_file(),
        "loader recovery removed an unknown lock owner"
    );
}

#[test]
fn a_failed_recovery_lease_read_fails_closed() {
    /*
     * Even with a dead main-lock owner, normal recovery may not delete the lock or
     * start the renderer when the cleanup lease cannot be read.
     */
    let driver = DriverFixture::new("lock-lease-read");
    let fail_bin = driver.file("fail-bin");
    write_executable(
        &fail_bin.join("tmux"),
        r#"#!/bin/sh
if [ "${1:-}" = show ] && [ "${2:-}" = -sqv ] \
  && [ "${3:-}" = @GHC_SL_LOCK_RECOVERY_OWNER ]; then
  exit 1
fi
exec "$GHC_TMUX_REAL_TMUX" "$@"
"#,
    );
    driver.set_renderer(
        r#"#!/bin/sh
: >"$GHC_TEST_DIR/ipc-failure-renderer-ran"
exit 0
"#,
    );
    fs::write(driver.lock(), format!("{DEAD_PID}\n")).expect("write stale lock");
    driver.set(RECOVERY_OWNER, &std::process::id().to_string());
    driver.set(GENERATION, "49");
    driver.set(ACTIVE, "1");
    let mut contender = driver.driver();
    contender
        .env("PATH", format!("{}:/usr/bin:/bin", fail_bin.display()))
        .env("GHC_TMUX_REAL_TMUX", real_tmux());
    run(contender, "the driver failed");
    assert!(
        !driver.file("ipc-failure-renderer-ran").exists() && driver.lock().is_file(),
        "a failed cleanup-lease read did not fail closed"
    );
}
