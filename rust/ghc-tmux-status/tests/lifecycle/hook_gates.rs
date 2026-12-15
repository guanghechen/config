/*!
 * Renderer hooks are gated in-server: events that cannot change renderer-owned
 * state must not start a renderer process. A counting stand-in replaces the
 * renderer so each case observes exactly which applies were launched.
 */

use std::collections::BTreeSet;
use std::fs;
use std::path::PathBuf;
use std::thread;
use std::time::{Duration, Instant};

use crate::common::{TerminalClient, TmuxServer, Workspace, read_text, write_executable};
use crate::support::{LoaderHome, Scheduler};

/// A server with sessions `main` and `work`, loaded with the counting renderer, and a client on `main`.
struct GateFixture {
    client: TerminalClient,
    server: TmuxServer,
    calls: PathBuf,
    /// Owns the sockets and the call log for the fixture's lifetime.
    _workspace: Workspace,
}

impl GateFixture {
    fn new(name: &str) -> Self {
        let workspace = Workspace::new(name);
        let home = LoaderHome::new(&workspace, Scheduler::Inert);
        let calls = workspace.join("renderer-calls");
        write_executable(
            &home.renderer_path(),
            &format!(
                "#!/bin/sh\n\
                 if [ \"$1\" = protocol ]; then cat \"{protocol}\"; exit 0; fi\n\
                 if [ \"$1\" = apply ] && [ \"$2\" != theme-loaded ]; then echo \"$2\" >>\"{calls}\"; fi\n\
                 exit 0\n",
                protocol = home.protocol_path().display(),
                calls = calls.display(),
            ),
        );

        let server = TmuxServer::new(&workspace, "tmux");
        server.run(
            "new-session -d -s main -x 200 -y 40"
                .split_whitespace()
                .chain(["sleep 600"]),
        );
        server.run(["new-session", "-d", "-s", "work", "sleep 600"]);
        home.adopt(&server);
        server.run(["set", "-g", "@GHC_SL_MODE", "02"]);
        home.load(&server.tmux_env("main:"));
        assert_eq!(
            server.run(["show", "-sqv", "@GHC_SL_SCHED_ACTIVE"]),
            "1",
            "the loader did not activate status02"
        );

        let client = TerminalClient::attach(&server, &workspace, "main", 200, 40);
        // Let the attach's own launches land before the first observed case.
        thread::sleep(Duration::from_millis(800));
        Self {
            client,
            server,
            calls,
            _workspace: workspace,
        }
    }

    fn launched(&self) -> BTreeSet<String> {
        read_text(&self.calls)
            .split_whitespace()
            .map(str::to_string)
            .collect()
    }

    fn assert_launches(&self, label: &str, action: impl FnOnce(), expected: &[&str]) {
        fs::write(&self.calls, "").expect("reset renderer calls");
        let expected: BTreeSet<String> = expected.iter().map(|event| event.to_string()).collect();
        action();
        /*
         * Background applies land asynchronously: wait for the expected set, then keep
         * observing so a late or extra launch cannot leak into the next case.
         */
        let start = Instant::now();
        while start.elapsed() < Duration::from_secs(3)
            && (self.launched() != expected || start.elapsed() < Duration::from_millis(800))
        {
            thread::sleep(Duration::from_millis(100));
        }
        thread::sleep(Duration::from_millis(500));
        assert_eq!(self.launched(), expected, "{label}");
    }

    fn resize(&self, widths: &[u16]) {
        for &width in widths {
            self.client.resize(width, 40);
            thread::sleep(Duration::from_millis(50));
        }
    }
}

#[test]
fn resizes_launch_renders_only_under_auto_rows() {
    let gate = GateFixture::new("gates-resize");
    // Fixed two-row layout (rows unset): width changes cannot change renderer state.
    gate.assert_launches("two-row resize", || gate.resize(&[190, 180, 170]), &[]);
    // Auto rows resolve layout from attached widths, so resizes reconcile again.
    gate.server.run(["set", "-g", "@GHC_SL_ROWS", "auto"]);
    gate.assert_launches(
        "auto resize",
        || gate.resize(&[160, 150]),
        &["client-resized"],
    );
    gate.server.run(["set", "-g", "@GHC_SL_ROWS", "2"]);
    gate.assert_launches("explicit two-row resize", || gate.resize(&[140]), &[]);
}

#[test]
fn hidden_sessions_launch_nothing() {
    // Popup and agent sessions are status-off groups that never appear in a list.
    let gate = GateFixture::new("gates-hidden");
    let run = |args: &[&str]| {
        gate.server.run(args);
    };
    gate.assert_launches(
        "popup created",
        || run(&["new-session", "-d", "-s", "_popup@main"]),
        &[],
    );
    gate.assert_launches(
        "agent created",
        || run(&["new-session", "-d", "-s", "claude-0a1b"]),
        &[],
    );
    run(&["set", "-t", "=_popup@main:", "status", "off"]);
    let client = gate.client.name();
    gate.assert_launches(
        "switch to status-off session",
        || run(&["switch-client", "-c", client, "-t", "=_popup@main:"]),
        &[],
    );
    gate.assert_launches(
        "switch to listed session",
        || run(&["switch-client", "-c", client, "-t", "=main:"]),
        &["session-changed"],
    );
    gate.assert_launches(
        "agent closed",
        || run(&["kill-session", "-t", "=claude-0a1b:"]),
        &[],
    );
}

#[test]
fn a_listed_session_event_launches_only_its_own_render() {
    let gate = GateFixture::new("gates-listed");
    let run = |args: &[&str]| {
        gate.server.run(args);
    };
    gate.assert_launches(
        "listed created",
        || run(&["new-session", "-d", "-s", "listed"]),
        &["session-created"],
    );
    gate.assert_launches(
        "listed closed",
        || run(&["kill-session", "-t", "=listed:"]),
        &["session-closed"],
    );
    gate.assert_launches(
        "listed renamed",
        || run(&["rename-session", "-t", "=work:", "work2"]),
        &["session-renamed"],
    );
}
