use std::fmt::Debug;
use std::thread;
use std::time::{Duration, Instant};

/**
 * How long a condition may take. Generous because tests run in parallel and tmux
 * work happens in background jobs; a passing wait returns as soon as it holds. A
 * check whose timing is part of the behavior asserts its own bound on top.
 */
const TIMEOUT: Duration = Duration::from_secs(10);
const POLL: Duration = Duration::from_millis(20);

/// Polls `condition` until it holds; panics naming `what` after the timeout.
pub fn wait_until(what: &str, condition: impl FnMut() -> bool) {
    poll(
        condition,
        |held| *held,
        |_| format!("timed out waiting for {what}"),
    );
}

/// Polls `read` until it returns `expected`; panics with the last value after the timeout.
pub fn wait_for_value<T>(what: &str, expected: T, read: impl FnMut() -> T)
where
    T: Debug + PartialEq,
{
    poll(
        read,
        |actual| *actual == expected,
        |actual| {
            format!("timed out waiting for {what}: expected {expected:?}, last saw {actual:?}")
        },
    );
}

/// Polls `read` until `matches` accepts its value; panics with the last value after the timeout.
pub fn wait_for_match(
    what: &str,
    read: impl FnMut() -> String,
    mut matches: impl FnMut(&str) -> bool,
) {
    poll(
        read,
        |value| matches(value),
        |value| format!("timed out waiting for {what}; last saw {value:?}"),
    );
}

fn poll<T>(
    mut read: impl FnMut() -> T,
    mut accepts: impl FnMut(&T) -> bool,
    timed_out: impl Fn(&T) -> String,
) {
    let deadline = Instant::now() + TIMEOUT;
    loop {
        let value = read();
        if accepts(&value) {
            return;
        }
        assert!(Instant::now() < deadline, "{}", timed_out(&value));
        thread::sleep(POLL);
    }
}
