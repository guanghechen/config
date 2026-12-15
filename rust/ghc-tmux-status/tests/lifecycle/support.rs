/*!
 * Fixtures shared by the lifecycle scenarios: a server with one session, a HOME
 * deployed for script/load-theme.sh, and tmux stand-ins placed first on PATH.
 */

use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

use crate::common::{
    BoundedCommand, ControlClient, TmuxHome, TmuxServer, Workspace, assert_success, outside_tmux,
    path_with, read_text, real_tmux, renderer_binary, repo_dir, wait_for_value, wait_until,
    write_executable,
};

/// How a status02 status-left starts once the scheduler driver owns it.
pub const DRIVER: &str = "#($HOME/.config/tmux/script/status-scheduler.sh)";

/**
 * Runs the first tmux call at once, then holds its result for half a second, so a
 * test can change server state after the call read it but before the caller acts.
 */
pub const HOLD_FIRST_RESULT: &str = r#"#!/bin/sh
if (set -C; : >"$GHC_TMUX_FIRST_CALL") 2>/dev/null; then
  "$GHC_TMUX_REAL_TMUX" "$@" >"$GHC_TMUX_FIRST_STDOUT" 2>"$GHC_TMUX_FIRST_STDERR"
  status=$?
  : >"$GHC_TMUX_FIRST_READY"
  sleep 0.5
  cat "$GHC_TMUX_FIRST_STDOUT"
  cat "$GHC_TMUX_FIRST_STDERR" >&2
  exit "$status"
fi
exec "$GHC_TMUX_REAL_TMUX" "$@"
"#;

/**
 * Holds the first tmux call for half a second before it reaches the server, so a
 * test can change server state between the caller's start and its first read.
 */
pub const DELAY_FIRST_CALL: &str = r#"#!/bin/sh
if (set -C; : >"$GHC_TMUX_FIRST_CALL") 2>/dev/null; then
  : >"$GHC_TMUX_FIRST_READY"
  sleep 0.5
fi
exec "$GHC_TMUX_REAL_TMUX" "$@"
"#;

/// A scheduler driver that exits at once, so status jobs cannot trigger renders.
const INERT_DRIVER: &str = "#!/bin/sh\nexit 0\n";

/// One session named `lifecycle`; its pane is the TMUX_PANE context of pane-scoped renders.
pub struct Lifecycle {
    pub server: TmuxServer,
    pub pane: String,
    pub tmux_env: String,
    pub workspace: Workspace,
}

impl Lifecycle {
    pub fn new(name: &str) -> Self {
        let workspace = Workspace::new(name);
        let server = TmuxServer::new(&workspace, "tmux");
        server.run(
            "new-session -d -s lifecycle -x 120 -y 30"
                .split_whitespace()
                .chain(["sleep 600"]),
        );
        let pane = server.format("lifecycle:0.0", "#{pane_id}");
        let tmux_env = server.tmux_env(&pane);
        Self {
            workspace,
            server,
            pane,
            tmux_env,
        }
    }

    /// The renderer acting on this server, as a hook started outside any pane does.
    pub fn renderer(&self) -> Command {
        let mut command = outside_tmux(renderer_binary());
        command.env("TMUX", &self.tmux_env);
        command
    }

    /// Expands `format` in the lifecycle session.
    pub fn state(&self, format: &str) -> String {
        self.server.format(&self.pane, format)
    }

    /// status02 with an active scheduler of `generation`, as after a converged load.
    pub fn active_status02(&self, generation: u32) {
        let generation = generation.to_string();
        self.set_options(&[
            ("-g", "@GHC_SL_MODE", "02"),
            ("-s", "@GHC_SL_SCHED_ACTIVE", "1"),
            ("-s", "@GHC_SL_SCHED_GEN", &generation),
            ("-g", "status", "on"),
        ]);
    }

    /// status02 fenced at `generation`, as the loader leaves it before activation.
    pub fn fenced_status02(&self, generation: u32) {
        let (generation, revision) = (generation.to_string(), format!("fenced:{generation}"));
        self.set_options(&[
            ("-g", "@GHC_SL_MODE", "02"),
            ("-s", "@GHC_SL_SCHED_ACTIVE", "0"),
            ("-s", "@GHC_SL_SCHED_GEN", &generation),
            ("-s", "@GHC_SL_RENDER_REV", &revision),
            ("-g", "status", "on"),
        ]);
    }

    pub fn set_options(&self, options: &[(&str, &str, &str)]) {
        for (scope, option, value) in options {
            self.server.run(["set", scope, option, value]);
        }
    }
}

/// A lifecycle server whose global HOME is a loader home with the built renderer, after one load.
pub fn loaded_lifecycle(name: &str) -> (Lifecycle, LoaderHome) {
    let (lifecycle, home, _) = loaded_lifecycle_with_clients(name, 0);
    (lifecycle, home)
}

/**
 * [`loaded_lifecycle`] with `count` control clients attached to the session. They
 * attach before the load installs the renderer hooks: a hook-driven background
 * render would otherwise race the scenario's own render.
 */
pub fn loaded_lifecycle_with_clients(
    name: &str,
    count: usize,
) -> (Lifecycle, LoaderHome, Vec<ControlClient>) {
    let lifecycle = Lifecycle::new(name);
    let clients = (0..count)
        .map(|_| ControlClient::attach(&lifecycle.server, "lifecycle"))
        .collect();
    let home = LoaderHome::new(&lifecycle.workspace, Scheduler::Real);
    home.link_renderer();
    home.adopt(&lifecycle.server);
    home.load(&lifecycle.tmux_env);
    (lifecycle, home, clients)
}

pub enum Scheduler {
    /// The repository's status scheduler driver.
    Real,
    /// A driver that exits at once: status jobs of terminal clients stay out of the way.
    Inert,
}

/**
 * A HOME with what script/load-theme.sh reads: itself, the renderer protocol, the
 * scheduler driver and the theme confs it sources. The renderer is up to the test.
 */
pub struct LoaderHome {
    home: TmuxHome,
}

impl LoaderHome {
    pub fn new(workspace: &Workspace, scheduler: Scheduler) -> Self {
        let home = TmuxHome::new(workspace, "loader-home");
        home.install_script("load-theme.sh");
        home.install_script("renderer-protocol");
        match scheduler {
            Scheduler::Real => home.install_script("status-scheduler.sh"),
            Scheduler::Inert => {
                write_executable(&home.script_path("status-scheduler.sh"), INERT_DRIVER)
            }
        }
        let conf = home.path().join(".config/tmux/conf");
        fs::create_dir_all(conf.join("theme")).expect("create theme conf dir");
        let repo_conf = repo_dir().join("conf");
        let confs = [
            "theme.tmux.conf",
            "theme/status01.tmux.conf",
            "theme/status02.tmux.conf",
            "theme/panestatus01.tmux.conf",
            "theme/panestatus02.tmux.conf",
        ];
        for name in confs {
            fs::copy(repo_conf.join(name), conf.join(name)).expect("install theme conf");
        }
        Self { home }
    }

    pub fn path(&self) -> &Path {
        self.home.path()
    }

    pub fn renderer_path(&self) -> PathBuf {
        self.home.renderer_path()
    }

    pub fn protocol_path(&self) -> PathBuf {
        self.home.script_path("renderer-protocol")
    }

    pub fn link_renderer(&self) {
        self.home.link_renderer();
    }

    /// Makes this the server's global HOME, which hooks and status jobs expand.
    pub fn adopt(&self, server: &TmuxServer) {
        let home = self.path().to_str().expect("home path");
        server.run(["set-environment", "-g", "HOME", home]);
    }

    /// Runs the loader against a server, as tmux.conf's run-shell does; it must succeed.
    pub fn load(&self, tmux_env: &str) {
        let output = outside_tmux("bash")
            .arg(self.home.script_path("load-theme.sh"))
            .env("HOME", self.path())
            .env("TMUX", tmux_env)
            .bounded_output();
        assert_success(&output, "load-theme.sh");
    }
}

/// A tmux stand-in at `<dir>/bin/tmux`; calls it lets through reach the real tmux.
pub struct ScriptedTmux {
    dir: PathBuf,
}

impl ScriptedTmux {
    pub fn install(workspace: &Workspace, name: &str, script: &str) -> Self {
        let dir = workspace.join(name);
        write_executable(&dir.join("bin/tmux"), script);
        Self { dir }
    }

    /// A file in the proxy's directory, for logs and handshakes.
    pub fn file(&self, name: &str) -> PathBuf {
        self.dir.join(name)
    }

    /// Sends `command`'s tmux calls through the stand-in.
    pub fn route<'a>(&self, command: &'a mut Command) -> &'a mut Command {
        command
            .env("PATH", path_with(&self.dir.join("bin")))
            .env("GHC_TMUX_REAL_TMUX", real_tmux())
            .env("GHC_TMUX_FIRST_CALL", self.file("first-call"))
            .env("GHC_TMUX_FIRST_READY", self.file("first-ready"))
            .env("GHC_TMUX_FIRST_STDOUT", self.file("first-stdout"))
            .env("GHC_TMUX_FIRST_STDERR", self.file("first-stderr"))
            .env("GHC_TMUX_CALL_LOG", self.file("calls"))
    }

    /// Calls recorded by a logging stand-in, one per line.
    pub fn calls(&self) -> Vec<String> {
        read_text(&self.file("calls"))
            .lines()
            .map(str::to_string)
            .collect()
    }
}

pub fn wait_for_file(path: &Path) {
    wait_until(&path.display().to_string(), || path.exists());
}

/// `mode \t active \t status-left \t status-interval`, the converged-status02 witness.
pub const LOADER_STATE: &str =
    "#{@GHC_SL_MODE}\t#{@GHC_SL_SCHED_ACTIVE}\t#{status-left}\t#{status-interval}";

/// Whether a [`LOADER_STATE`] shows status02 active, driven by the scheduler each second.
pub fn is_active_status02(state: &str) -> bool {
    state.starts_with(&format!("02\t1\t{DRIVER}")) && state.ends_with("\t1")
}

/// The refresh proxy that refresh, witness and status-off scenarios route the renderer through.
pub const REFRESH_PROXY: &str = include_str!("fixtures/refresh-proxy.sh");

/// Waits until `count` clients are attached to `server`.
pub fn wait_for_clients(server: &TmuxServer, count: usize) {
    wait_for_value("the attached client count", count, || {
        server.client_names().len()
    });
}
