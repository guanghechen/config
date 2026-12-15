/*!
 * The status driver as an independent status job: its fault handling around the
 * renderer it launches. A crash loop is fenced, an ordinary error is not, an old
 * worker cannot fence a newer generation, a hung renderer stays an isolated child,
 * and TERM, which any refresh-client sends to a running status job, is a restart
 * notice rather than a stop request.
 */

use std::fs;
use std::thread;
use std::time::Duration;

use crate::common::{
    BoundedCommand, bounded_wait, path_with, read_text, signal, wait_for_match, wait_for_value,
    wait_until, which, write_executable,
};
use crate::support::{
    ACTIVE, DriverFixture, GENERATION, HEARTBEAT, METRIC, RecordingTmux, assert_all_succeeded,
    read_lines, run_concurrently,
};

/// The status-left that runs the deployed driver as a status job, as the theme does.
const DRIVER_FORMAT: &str = "#($HOME/.config/tmux/script/status-scheduler.sh)ALIVE";

const CRASHING_RENDERER: &str = r#"#!/bin/sh
printf '%s\n' "$*" >>"$GHC_TEST_DIR/crash-renderer-args"
printf '%s\n' "${GHC_TMUX_STATUS_SCHEDULER_SNAPSHOT-}" >>"$GHC_TEST_DIR/crash-renderer-snapshots"
printf '%s\n' "$$" >>"$GHC_TEST_DIR/crashes"
kill -KILL "$$"
"#;

const FAILING_RENDERER: &str = r#"#!/bin/sh
printf '%s\n' "$*" >"$GHC_TEST_DIR/normal-renderer-args"
printf '%s\n' "${GHC_TMUX_STATUS_SCHEDULER_SNAPSHOT-}" >"$GHC_TEST_DIR/normal-renderer-snapshot"
exit 1
"#;

const CRASHING_LATE_RENDERER: &str = r#"#!/bin/sh
: >"$GHC_TEST_DIR/stale-started"
sleep 0.3
kill -KILL "$$"
"#;

/**
 * Hangs until a test ends it, and otherwise for as long as its workspace exists: a
 * failed test drops the workspace, which ends the renderer instead of leaving it.
 */
const HANGING_RENDERER: &str = r#"#!/bin/sh
printf '%s\n' "$$" >>"$GHC_TEST_DIR/hangs"
while [ -d "$GHC_TEST_DIR" ]; do sleep 0.1; done
"#;

const SLOW_RENDERER: &str = r#"#!/bin/sh
: >"$GHC_TEST_DIR/term-renderer-started"
sleep 0.5
: >"$GHC_TEST_DIR/term-renderer-completed"
"#;

#[test]
fn a_crashing_renderer_is_fenced_after_one_run() {
    let driver = DriverFixture::new("driver-crash");
    driver.set_renderer(CRASHING_RENDERER);
    let _client = driver.attach_client();
    driver.set(GENERATION, "42");
    driver.set(ACTIVE, "1");
    driver
        .server
        .run(["set", "-g", "status-left", DRIVER_FORMAT]);
    wait_for_value("the crash fence", "0".to_string(), || driver.get(ACTIVE));
    // Status jobs keep starting the driver every second; none may run the renderer again.
    thread::sleep(Duration::from_millis(1200));

    assert_eq!(
        read_lines(&driver.file("crashes")).len(),
        1,
        "the renderer crash loop was not stopped"
    );
    assert_eq!(
        read_text(&driver.file("crash-renderer-args")),
        "scheduler-tick",
        "invalid scheduler state did not use the live-read fallback"
    );
    assert_eq!(
        read_text(&driver.file("crash-renderer-snapshots")),
        "",
        "invalid scheduler state leaked a transported snapshot"
    );
    driver.server.run(["display-message", "-p", "#{pid}:alive"]);
}

#[test]
fn an_ordinary_renderer_error_keeps_the_scheduler_recoverable() {
    // Exit 1 is the normal application-error boundary; lease-based recovery must survive it.
    let driver = DriverFixture::new("driver-error");
    driver.set_renderer(FAILING_RENDERER);
    let cleanup_bin = driver.file("cleanup-bin");
    for program in ["rm", "unlink"] {
        write_executable(
            &cleanup_bin.join(program),
            &format!(
                r#"#!/bin/sh
printf '%s\n' {program} >>"$GHC_TEST_DIR/cleanup-calls"
exec '{}' "$@"
"#,
                which(program).display()
            ),
        );
    }
    driver.set(GENERATION, "43");
    driver.set(ACTIVE, "1");
    driver.set(METRIC, "43:9:9999999999:0");
    driver.set(HEARTBEAT, "43:11:9999999999:0");

    let status = driver
        .driver()
        .env("PATH", path_with(&cleanup_bin))
        .bounded_status();
    assert!(status.success(), "the driver failed: {status:?}");
    assert_eq!(
        driver.get(ACTIVE),
        "1",
        "an ordinary renderer error permanently fenced the scheduler"
    );
    assert_eq!(
        read_text(&driver.file("cleanup-calls")),
        "rm",
        "normal release did not use one cleanup process"
    );
    let leftovers: Vec<_> = fs::read_dir(driver.lock_dir())
        .expect("read lock dir")
        .collect();
    assert!(
        leftovers.is_empty(),
        "normal release left lock artifacts: {leftovers:?}"
    );
    assert_eq!(
        read_text(&driver.file("normal-renderer-args")),
        "scheduler-tick",
        "the driver did not run a scheduler tick"
    );
    assert_eq!(
        read_text(&driver.file("normal-renderer-snapshot")),
        "1\t43\t43:9:9999999999:0\t43:11:9999999999:0",
        "the driver did not transport its valid scheduler snapshot to the renderer"
    );
}

#[test]
fn an_old_worker_crash_cannot_fence_a_newer_generation() {
    // An abnormally terminated old worker races a reload that activates a new generation.
    let driver = DriverFixture::new("driver-stale-worker");
    driver.set_renderer(CRASHING_LATE_RENDERER);
    let _client = driver.attach_client();
    driver.set(GENERATION, "44");
    driver.set(ACTIVE, "1");
    driver
        .server
        .run(["set", "-g", "status-left", DRIVER_FORMAT]);
    wait_until("the old worker's renderer to start", || {
        driver.file("stale-started").exists()
    });
    // One queue: a status job started between these would run the new generation.
    driver.server.run(
        "set -s @GHC_SL_SCHED_GEN 45 ; set -s @GHC_SL_SCHED_ACTIVE 1 ; set -g status-left ALIVE"
            .split_whitespace(),
    );
    // The old worker releases the lock once its crash handling, fence included, is done.
    wait_until("the old worker to finish", || !driver.lock().exists());
    assert_eq!(
        driver.get(ACTIVE),
        "1",
        "an old driver failure fenced a newer generation"
    );
}

#[test]
fn a_hung_renderer_holds_the_lock_against_contenders() {
    // The hung renderer stays an isolated child: tmux remains responsive, and the lock turns contenders away.
    let driver = DriverFixture::new("driver-hung");
    driver.set_renderer(HANGING_RENDERER);
    let _client = driver.attach_client();
    driver.set(GENERATION, "46");
    driver.set(ACTIVE, "1");
    driver
        .server
        .run(["set", "-g", "status-left", DRIVER_FORMAT]);
    let hangs = driver.file("hangs");
    wait_until("the hung renderer to start", || {
        !read_text(&hangs).is_empty()
    });

    let proxy = RecordingTmux::new(&driver.workspace, "contender-bin");
    let statuses = run_concurrently((0..20).map(|_| {
        let mut contender = driver.driver();
        proxy.apply(&mut contender);
        contender
    }));
    assert_all_succeeded(&statuses, "a contending driver failed");
    assert_eq!(
        read_lines(&hangs).len(),
        1,
        "the hung renderer spawned duplicate format jobs"
    );
    let calls = proxy.calls();
    assert!(
        calls.is_empty(),
        "contention with a live scheduler owner entered tmux recovery: {calls:#?}"
    );
    driver.server.run(["display-message", "-p", "#{pid}:alive"]);

    let hang_pid = read_lines(&hangs).pop().expect("hung renderer pid");
    assert!(
        signal(&hang_pid, "-0"),
        "the recorded hung renderer is not alive: {hang_pid}"
    );
    /*
     * The driver publishes the renderer as a lock owner only after starting it, so
     * the renderer's own record of its pid can come first.
     */
    wait_for_match(
        "the atomic scheduler lock to publish driver and renderer ownership",
        || read_text(driver.lock()),
        |owner| {
            owner
                .split_once(':')
                .is_some_and(|(_, renderer)| renderer == hang_pid)
        },
    );
    assert!(
        driver.lock().is_file(),
        "the scheduler lock is not a regular file"
    );

    driver.set(ACTIVE, "0");
    driver.server.run(["set", "-g", "status-left", "ALIVE"]);
    signal(&hang_pid, "-TERM");
    wait_until(
        "the lock to be released after the hung renderer ends",
        || !driver.lock().exists(),
    );
}

#[test]
fn term_while_the_renderer_runs_lets_the_claimed_task_finish() {
    let driver = DriverFixture::new("driver-term-renderer");
    driver.set_renderer(SLOW_RENDERER);
    driver.set(GENERATION, "50");
    driver.set(ACTIVE, "1");
    let mut job = driver.driver().spawn().expect("spawn driver");
    wait_until("the renderer to start", || {
        driver.file("term-renderer-started").exists()
    });
    assert!(
        signal(&job.id().to_string(), "-TERM"),
        "the driver was gone before TERM"
    );
    let status = bounded_wait(&mut job, "the driver");
    assert!(
        status.success(),
        "a TERM restart notice failed the driver: {status:?}"
    );
    assert!(
        driver.file("term-renderer-completed").exists(),
        "a TERM restart notice killed the renderer before its task completed"
    );
    assert!(
        driver.get(ACTIVE) == "1" && !driver.lock().exists(),
        "a TERM restart notice fenced the scheduler or leaked the lock"
    );
}

#[test]
fn term_during_the_delay_keeps_the_tick() {
    let driver = DriverFixture::new("driver-term-delay");
    driver.set_renderer(SLOW_RENDERER);
    driver.set(GENERATION, "50");
    driver.set(ACTIVE, "1");
    let mut job = driver
        .driver()
        .env("GHC_TMUX_STATUS_DRIVER_DELAY_SECONDS", "0.5")
        .spawn()
        .expect("spawn driver");
    // TERM lands inside the driver's half-second delay, before the renderer starts.
    thread::sleep(Duration::from_millis(200));
    signal(&job.id().to_string(), "-TERM");
    bounded_wait(&mut job, "the driver after TERM");
    assert!(
        driver.file("term-renderer-completed").exists(),
        "TERM during the driver delay dropped the scheduler tick"
    );
    driver.server.run(["display-message", "-p", "#{pid}:alive"]);
}
