/*!
 * Bounded child processes: a wedged tmux, renderer or script fails its test with the
 * command that hung, instead of hanging the whole run.
 */

use std::io;
use std::process::{Child, Command, ExitStatus, Output, Stdio};
use std::sync::mpsc;
use std::thread;
use std::time::{Duration, Instant};

/// How long one command may run; far above any command the tests expect to finish.
const TIMEOUT: Duration = Duration::from_secs(60);
const POLL: Duration = Duration::from_millis(5);

/// `Command::output` and `Command::status` that fail the test after the timeout.
pub trait BoundedCommand {
    /**
     * Runs the command with stdin closed and collects its output. Output is read
     * until the command exits, so a background process that keeps the pipes open
     * counts against the same deadline.
     */
    fn bounded_output(&mut self) -> Output;

    /// Runs the command with the stdio it was configured with, like `Command::status`.
    fn bounded_status(&mut self) -> ExitStatus;
}

impl BoundedCommand for Command {
    fn bounded_output(&mut self) -> Output {
        let what = format!("{self:?}");
        let child = self
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .unwrap_or_else(|error| panic!("spawn {what}: {error}"));
        reap(child, &what, Child::wait_with_output)
    }

    fn bounded_status(&mut self) -> ExitStatus {
        let what = format!("{self:?}");
        let child = self
            .spawn()
            .unwrap_or_else(|error| panic!("spawn {what}: {error}"));
        reap(child, &what, |mut child| child.wait())
    }
}

/**
 * Waits for `child` like `Child::wait`, and fails the test naming `what` after the
 * timeout. It polls, which delays each return by a few milliseconds: use it for the
 * few children a test keeps a handle on, not for per-command runs.
 */
pub fn bounded_wait(child: &mut Child, what: &str) -> ExitStatus {
    let deadline = Instant::now() + TIMEOUT;
    loop {
        if let Some(status) = child.try_wait().expect("poll child") {
            return status;
        }
        if Instant::now() >= deadline {
            let _ = child.kill();
            let _ = child.wait();
            panic!("{what} did not finish within {TIMEOUT:?}");
        }
        thread::sleep(POLL);
    }
}

/// Waits for an owned `child` and collects its output, failing the test naming `what` after the timeout.
pub fn bounded_wait_with_output(child: Child, what: &str) -> Output {
    reap(child, what, Child::wait_with_output)
}

/**
 * Finishes an owned `child` on a thread, so a command returns as soon as it exits;
 * tests run thousands of tmux commands, where polling latency would add up. Until
 * that thread reaps the child its pid cannot be reused, so a timeout kills by pid.
 */
fn reap<T: Send + 'static>(
    child: Child,
    what: &str,
    finish: impl FnOnce(Child) -> io::Result<T> + Send + 'static,
) -> T {
    let pid = child.id().to_string();
    let (sender, receiver) = mpsc::channel();
    thread::spawn(move || {
        let _ = sender.send(finish(child));
    });
    match receiver.recv_timeout(TIMEOUT) {
        Ok(result) => result.unwrap_or_else(|error| panic!("wait for {what}: {error}")),
        Err(_) => {
            let _ = kill(&pid, "-KILL");
            panic!("{what} did not finish within {TIMEOUT:?}");
        }
    }
}

/// Asserts that a command succeeded, showing its stderr when it did not.
pub fn assert_success(output: &Output, context: &str) {
    assert!(
        output.status.success(),
        "{context} failed ({}): {}",
        output.status,
        String::from_utf8_lossy(&output.stderr)
    );
}

/**
 * Sends `signal` (as `kill` names it, e.g. `-TERM`) to `pid` and reports whether it
 * was delivered; `-0` delivers nothing and only checks that the process exists.
 */
pub fn signal(pid: &str, signal: &str) -> bool {
    kill(pid, signal).expect("run kill")
}

/**
 * Whether `pid` names a process this user can signal. Workspaces belong to this user,
 * so a process that cannot be signalled did not create one; when `kill` itself
 * cannot run, the process counts as existing.
 */
pub(super) fn process_exists(pid: u32) -> bool {
    kill(&pid.to_string(), "-0").unwrap_or(true)
}

/// `kill <signal> <pid>` through the shell's builtin; `None` when it could not run.
fn kill(pid: &str, signal: &str) -> Option<bool> {
    Command::new("sh")
        .args(["-c", "kill \"$1\" \"$2\" 2>/dev/null", "sh", signal, pid])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
        .ok()
        .map(|status| status.success())
}
