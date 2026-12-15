use std::process::{Child, Stdio};
use std::sync::atomic::{AtomicUsize, Ordering};

use super::fixture::Workspace;
use super::server::TmuxServer;
use super::wait::wait_until;

/**
 * A control-mode client attached to `target`, gone on drop.
 *
 * Its stdin stays open for its lifetime: control mode detaches at end of input.
 */
pub struct ControlClient {
    child: Child,
    name: String,
}

impl ControlClient {
    pub fn attach(server: &TmuxServer, target: &str) -> Self {
        let child = server
            .command()
            .args(["-C", "attach-session", "-t", target])
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .expect("spawn control client");
        let pid = child.id().to_string();
        let mut name = String::new();
        wait_until("the control client to attach", || {
            let clients = server.run(["list-clients", "-F", "#{client_pid} #{client_name}"]);
            name = clients
                .lines()
                .find_map(|line| line.strip_prefix(&format!("{pid} ")))
                .unwrap_or_default()
                .to_string();
            !name.is_empty()
        });
        Self { child, name }
    }

    pub fn name(&self) -> &str {
        &self.name
    }
}

impl Drop for ControlClient {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

/**
 * A client on a real terminal, gone on drop.
 *
 * tmux attaches inside a pane of a separate host server, which supplies the tty,
 * its size and typed input. Unlike a control-mode client it runs status jobs and
 * reads keys through its terminal, as a user's client does.
 */
pub struct TerminalClient {
    host: TmuxServer,
    name: String,
}

impl TerminalClient {
    pub fn attach(
        server: &TmuxServer,
        workspace: &Workspace,
        target: &str,
        width: u16,
        height: u16,
    ) -> Self {
        static NEXT: AtomicUsize = AtomicUsize::new(0);
        let host = TmuxServer::new(
            workspace,
            &format!("host-{}", NEXT.fetch_add(1, Ordering::Relaxed)),
        );
        let socket = server.socket().to_str().expect("socket path");
        let (width, height) = (width.to_string(), height.to_string());
        host.run([
            "new-session",
            "-d",
            "-s",
            "host",
            "-x",
            width.as_str(),
            "-y",
            height.as_str(),
            "env",
            "-u",
            "TMUX",
            "-u",
            "TMUX_PANE",
            "TERM=xterm-256color",
            "tmux",
            "-S",
            socket,
            "attach-session",
            "-t",
            target,
        ]);
        // A terminal client is named after its tty.
        let name = host.format("host:", "#{pane_tty}");
        wait_until("the terminal client to attach", || {
            server.client_names().contains(&name)
        });
        Self { host, name }
    }

    pub fn name(&self) -> &str {
        &self.name
    }

    /// Presses keys by tmux key name, e.g. `C-a` or `Enter`.
    pub fn press(&self, keys: &[&str]) {
        self.host
            .run(["send-keys", "-t", "host:"].iter().chain(keys));
    }

    /// Types `text` literally.
    pub fn type_text(&self, text: &str) {
        self.host.run(["send-keys", "-t", "host:", "-l", text]);
    }

    pub fn resize(&self, width: u16, height: u16) {
        let (width, height) = (width.to_string(), height.to_string());
        self.host.run([
            "resize-window",
            "-t",
            "host:",
            "-x",
            width.as_str(),
            "-y",
            height.as_str(),
        ]);
    }
}
