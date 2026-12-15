/*!
 * Fixtures shared across the scheduler tests: a recording tmux stand-in, a server
 * prepared for renderer scheduler ticks, and the status driver deployed in a HOME.
 */

use std::fs;
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::process::{Command, ExitStatus, Stdio};
use std::time::{SystemTime, UNIX_EPOCH};

use crate::common::{
    TerminalClient, TmuxHome, TmuxServer, Workspace, bounded_wait, outside_tmux, path_with,
    read_text, real_tmux, renderer_binary, write_executable,
};

pub const ACTIVE: &str = "@GHC_SL_SCHED_ACTIVE";
pub const GENERATION: &str = "@GHC_SL_SCHED_GEN";
pub const METRIC: &str = "@GHC_SL_METRIC_SCHED";
pub const HEARTBEAT: &str = "@GHC_SL_HEARTBEAT_SCHED";
pub const SESSION_STATES: &str = "@GHC_SL_SESSION_STATES";

/// Seconds since the Unix epoch, the clock scheduler states are written in.
pub fn unix_now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .expect("clock after the epoch")
        .as_secs()
}

/// A file's lines; a file not written yet has none.
pub fn read_lines(path: &Path) -> Vec<String> {
    read_text(path).lines().map(str::to_string).collect()
}

/// Asserts that every concurrent run exited successfully.
pub fn assert_all_succeeded(statuses: &[ExitStatus], context: &str) {
    assert!(
        statuses.iter().all(ExitStatus::success),
        "{context}: {statuses:?}"
    );
}

/// Starts every command before waiting for any, and returns their statuses.
pub fn run_concurrently(commands: impl IntoIterator<Item = Command>) -> Vec<ExitStatus> {
    let children: Vec<_> = commands
        .into_iter()
        .map(|mut command| command.spawn().expect("spawn concurrent command"))
        .collect();
    children
        .into_iter()
        .map(|mut child| bounded_wait(&mut child, "a concurrent command"))
        .collect()
}

/**
 * Asserts a scheduler state `<generation>:<sequence>:<due>:<lease>` whose
 * generation and sequence form `prefix` and whose lease is released.
 */
pub fn assert_state(actual: &str, prefix: &str, context: &str) {
    assert!(
        actual.starts_with(prefix) && actual.ends_with(":0"),
        "{context}: expected {prefix}*:0, got {actual:?}"
    );
}

/// A scheduler snapshot as the driver transports it.
pub fn snapshot(generation: &str, metric: &str, heartbeat: &str) -> String {
    format!("1\t{generation}\t{metric}\t{heartbeat}")
}

const TMUX_PROXY: &str = r#"#!/bin/sh
caller=$(ps -o comm= -p "$PPID" 2>/dev/null)
printf '%s\t%s\n' "${caller##*/}" "$*" >>"$GHC_TMUX_CALL_LOG"
case "$*" in *"${GHC_TMUX_FAIL_MATCH:-__never__}"*) exit 1 ;; esac
exec "$GHC_TMUX_REAL_TMUX" "$@"
"#;

/**
 * A tmux stand-in first on PATH. It records each call as `<caller>\t<arguments>`,
 * where the caller is the invoking process's command name, fails calls whose
 * arguments contain $GHC_TMUX_FAIL_MATCH, and forwards the rest to the real tmux.
 */
pub struct RecordingTmux {
    bin: PathBuf,
    log: PathBuf,
}

impl RecordingTmux {
    pub fn new(workspace: &Workspace, name: &str) -> Self {
        let bin = workspace.join(name);
        write_executable(&bin.join("tmux"), TMUX_PROXY);
        Self {
            log: workspace.join(format!("{name}.calls")),
            bin,
        }
    }

    /// The directory holding the stand-in, where tests may add other stand-ins.
    pub fn bin(&self) -> &Path {
        &self.bin
    }

    /// Routes `command`'s tmux calls through the stand-in.
    pub fn apply<'a>(&self, command: &'a mut Command) -> &'a mut Command {
        command
            .env("PATH", path_with(&self.bin))
            .env("GHC_TMUX_REAL_TMUX", real_tmux())
            .env("GHC_TMUX_CALL_LOG", &self.log)
    }

    /// Recorded lines: `<caller>\t<arguments>` per call.
    pub fn calls(&self) -> Vec<String> {
        read_lines(&self.log)
    }

    /// Calls from any caller whose arguments start with `prefix`.
    pub fn calls_with(&self, prefix: &str) -> Vec<String> {
        self.calls()
            .into_iter()
            .filter(|call| {
                call.split_once('\t')
                    .is_some_and(|(_, arguments)| arguments.starts_with(prefix))
            })
            .collect()
    }

    /// Calls from `caller` whose arguments start with `prefix`.
    pub fn count(&self, caller: &str, prefix: &str) -> usize {
        let line_prefix = format!("{caller}\t{prefix}");
        self.calls()
            .iter()
            .filter(|call| call.starts_with(&line_prefix))
            .count()
    }

    pub fn clear(&self) {
        let _ = fs::remove_file(&self.log);
    }
}

/**
 * A server prepared for renderer scheduler ticks: lifecycle active at generation
 * 777, with neither the metric nor the heartbeat task due.
 */
pub struct TickFixture {
    pub server: TmuxServer,
    pub proxy: RecordingTmux,
    tmux_env: String,
    metric_not_due: String,
    heartbeat_not_due: String,
    pub now: u64,
    /// Holds the scratch directory, with the server's socket, for the fixture's lifetime.
    _workspace: Workspace,
}

impl TickFixture {
    pub fn new(name: &str) -> Self {
        let workspace = Workspace::new(name);
        let server = TmuxServer::new(&workspace, "tmux");
        server.run("new-session -d -s scheduler -x 120 -y 30".split_whitespace());
        let now = unix_now();
        let fixture = Self {
            tmux_env: server.tmux_env("scheduler"),
            proxy: RecordingTmux::new(&workspace, "bin"),
            metric_not_due: format!("777:9:{}:0", now + 30),
            heartbeat_not_due: format!("777:11:{}:0", now + 60),
            now,
            server,
            _workspace: workspace,
        };
        fixture.set(ACTIVE, "1");
        fixture.set(GENERATION, "777");
        fixture.set(METRIC, &fixture.metric_not_due);
        fixture.set(HEARTBEAT, &fixture.heartbeat_not_due);
        fixture
    }

    pub fn metric_not_due(&self) -> &str {
        &self.metric_not_due
    }

    pub fn heartbeat_not_due(&self) -> &str {
        &self.heartbeat_not_due
    }

    pub fn set(&self, option: &str, value: &str) {
        self.server.run(["set", "-s", option, value]);
    }

    pub fn get(&self, option: &str) -> String {
        self.server.run(["show", "-sqv", option])
    }

    /// The lifecycle and both task states, in the order the driver snapshots them.
    pub fn scheduler_state(&self) -> [String; 4] {
        [ACTIVE, GENERATION, METRIC, HEARTBEAT].map(|option| self.get(option))
    }

    /// A renderer scheduler tick against this server.
    pub fn tick(&self) -> Command {
        let mut command = outside_tmux(renderer_binary());
        command.arg("scheduler-tick").env("TMUX", &self.tmux_env);
        command
    }

    /// A tick whose tmux calls go through the recording stand-in.
    pub fn proxied_tick(&self) -> Command {
        let mut command = self.tick();
        self.proxy.apply(&mut command);
        command
    }
}

/**
 * The status driver deployed in a HOME beside a renderer stand-in, against a
 * server with one session. Locks go to a private TMPDIR, so the lock path is known
 * and nothing lands in /tmp. Stand-ins find the test's files through
 * $GHC_TEST_DIR, which direct runs and status jobs both carry.
 */
pub struct DriverFixture {
    pub server: TmuxServer,
    pub home: TmuxHome,
    lock_dir: PathBuf,
    lock: PathBuf,
    tmux_env: String,
    pub workspace: Workspace,
}

impl DriverFixture {
    pub fn new(name: &str) -> Self {
        let workspace = Workspace::new(name);
        let home = TmuxHome::new(&workspace, "home");
        home.install_script("status-scheduler.sh");
        let lock_dir = workspace.join("locks");
        fs::create_dir(&lock_dir).expect("create lock dir");

        let server = TmuxServer::new(&workspace, "tmux");
        server.run("new-session -d -s driver -x 80 -y 24".split_whitespace());
        for (variable, value) in [
            ("HOME", home.path()),
            ("TMPDIR", lock_dir.as_path()),
            ("GHC_TEST_DIR", workspace.path()),
        ] {
            server.run([
                "set-environment",
                "-g",
                variable,
                value.to_str().expect("path"),
            ]);
        }
        server.run([
            "set-environment",
            "-g",
            "GHC_TMUX_STATUS_DRIVER_DELAY_SECONDS",
            "0.05",
        ]);
        server.run(["set", "-g", "status", "on"]);
        server.run(["set", "-g", "status-interval", "1"]);

        let server_pid = server.run(["display-message", "-p", "#{pid}"]);
        let uid = fs::metadata(workspace.path()).expect("workspace").uid();
        Self {
            lock: lock_dir.join(format!("ghc-tmux-status-scheduler-{uid}-{server_pid}.lock")),
            tmux_env: server.tmux_env("driver"),
            lock_dir,
            home,
            server,
            workspace,
        }
    }

    /// A path in the workspace, where stand-ins leave their evidence.
    pub fn file(&self, name: &str) -> PathBuf {
        self.workspace.join(name)
    }

    /// The scheduler lock the driver takes for this server.
    pub fn lock(&self) -> &Path {
        &self.lock
    }

    pub fn lock_dir(&self) -> &Path {
        &self.lock_dir
    }

    pub fn set_renderer(&self, script: &str) {
        write_executable(&self.home.renderer_path(), script);
    }

    pub fn set(&self, option: &str, value: &str) {
        self.server.run(["set", "-s", option, value]);
    }

    pub fn get(&self, option: &str) -> String {
        self.server.run(["show", "-sqv", option])
    }

    /// A direct driver run, as a status job starts it but without the delay.
    pub fn driver(&self) -> Command {
        let mut command = self.deployed_driver();
        command.env("GHC_TMUX_STATUS_DRIVER_DELAY_SECONDS", "0");
        command
    }

    /// The loader's lock recovery.
    pub fn recover(&self) -> Command {
        let mut command = self.deployed_driver();
        command.arg("--recover");
        command
    }

    /// Holds a real client on the session, so tmux runs status #() jobs.
    pub fn attach_client(&self) -> TerminalClient {
        TerminalClient::attach(&self.server, &self.workspace, "driver", 80, 24)
    }

    fn deployed_driver(&self) -> Command {
        let mut command = outside_tmux(self.home.script_path("status-scheduler.sh"));
        command
            .env("HOME", self.home.path())
            .env("TMPDIR", &self.lock_dir)
            .env("TMUX", &self.tmux_env)
            .env("GHC_TEST_DIR", self.workspace.path())
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null());
        command
    }
}
