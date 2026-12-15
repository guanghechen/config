use std::ffi::{OsStr, OsString};
use std::path::{Path, PathBuf};
use std::process::{Command, Output, Stdio};

use super::fixture::{Workspace, outside_tmux, text};
use super::process::BoundedCommand;

/**
 * An isolated tmux server on its own socket, killed on drop.
 *
 * The server starts with the first command that creates a session, and takes its
 * environment from that command. It reads no config file, its HOME is the
 * workspace and its shell is /bin/sh, so a pane without a command never runs the
 * developer's shell or startup files: those would also retitle panes and write to
 * the real HOME. A caller that needs another HOME or config overrides `HOME` on
 * `command()` or adds a `-f`; tmux loads every `-f` in order.
 */
pub struct TmuxServer {
    socket: PathBuf,
    home: PathBuf,
}

impl TmuxServer {
    /// A server on `<workspace>/<name>.sock`.
    pub fn new(workspace: &Workspace, name: &str) -> Self {
        Self {
            socket: workspace.join(format!("{name}.sock")),
            home: workspace.path().to_path_buf(),
        }
    }

    pub fn socket(&self) -> &Path {
        &self.socket
    }

    /// A `tmux -S <socket>` command for this server, for callers that need custom I/O or env.
    pub fn command(&self) -> Command {
        let mut command = outside_tmux("tmux");
        command
            .arg("-S")
            .arg(&self.socket)
            .args(["-f", "/dev/null"])
            .env("HOME", &self.home)
            .env("SHELL", "/bin/sh");
        command
    }

    /// Runs a command and returns its raw output, whether or not it succeeded.
    pub fn output<I, S>(&self, args: I) -> Output
    where
        I: IntoIterator<Item = S>,
        S: AsRef<OsStr>,
    {
        self.command().args(args).bounded_output()
    }

    /// Runs a command that must succeed and returns its stdout as text.
    pub fn run<I, S>(&self, args: I) -> String
    where
        I: IntoIterator<Item = S>,
        S: AsRef<OsStr>,
    {
        let args: Vec<OsString> = args.into_iter().map(|arg| arg.as_ref().into()).collect();
        let output = self.output(&args);
        assert!(
            output.status.success(),
            "tmux {args:?} failed: {}",
            String::from_utf8_lossy(&output.stderr)
        );
        text(&output.stdout)
    }

    /// Expands `format` against `target`, as `display-message -p` does.
    pub fn format(&self, target: &str, format: &str) -> String {
        self.run(["display-message", "-p", "-t", target, format])
    }

    /// The TMUX value a process in `pane` sees, so outside processes act as if run there.
    pub fn tmux_env(&self, pane: &str) -> String {
        self.format(pane, "#{socket_path},#{pid},0")
    }

    pub fn client_names(&self) -> Vec<String> {
        self.run(["list-clients", "-F", "#{client_name}"])
            .lines()
            .map(str::to_string)
            .collect()
    }
}

impl Drop for TmuxServer {
    fn drop(&mut self) {
        let _ = self
            .command()
            .arg("kill-server")
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status();
    }
}
