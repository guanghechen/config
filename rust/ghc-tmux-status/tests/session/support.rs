/*!
 * Assertions shared by the session tests.
 */

use std::process::Output;

use crate::common::assert_success;

/**
 * Asserts that a command succeeded without writing to either stream: run-shell
 * turns any output or a non-zero exit into view-mode.
 */
pub fn assert_silent_success(output: &Output, context: &str) {
    assert_success(output, context);
    assert!(
        output.stdout.is_empty() && output.stderr.is_empty(),
        "{context} leaked output: {}{}",
        String::from_utf8_lossy(&output.stdout),
        String::from_utf8_lossy(&output.stderr)
    );
}
