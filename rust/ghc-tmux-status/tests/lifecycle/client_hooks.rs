/*!
 * The renderer hooks installed by script/load-theme.sh. Each runs the renderer as
 * a failure-isolated background job and must converge per-session layouts from a
 * single event, including events whose source is already gone.
 */

use std::fs;
use std::path::PathBuf;
use std::thread;
use std::time::{Duration, Instant};

use crate::common::{
    TerminalClient, TmuxServer, Workspace, signal, wait_for_match, wait_for_value, write_executable,
};
use crate::support::{LoaderHome, Scheduler, wait_for_clients, wait_for_file};

/**
 * Stands in for the renderer: waits two seconds, runs the real one beneath it,
 * then writes to both streams and exits 23 to exercise the background job
 * failure boundary. Markers next to it trace its progress.
 */
const SLOW_FAILING_RENDERER: &str = r#"#!/bin/sh
printf '%s\n' "$$" >"$0.pid"
: >"$0.started"
sleep 2
: >"$0.before-real"
"$0.real" "$@"
printf '%s\n' 'renderer stdout must not reach tmux'
printf '%s\n' 'renderer stderr must not reach tmux' >&2
printf '%s\n' 23 >"$0.exit"
exit 23
"#;

/// Sessions `vscode` and `other` under a loader home whose hooks run the built renderer.
struct HookFixture {
    server: TmuxServer,
    home: LoaderHome,
    workspace: Workspace,
}

impl HookFixture {
    fn new(name: &str) -> Self {
        let workspace = Workspace::new(name);
        let server = TmuxServer::new(&workspace, "tmux");
        server.run(
            "new-session -d -s vscode -x 220 -y 40"
                .split_whitespace()
                .chain(["sleep 600"]),
        );
        server.run(
            "new-session -d -s other -x 100 -y 30"
                .split_whitespace()
                .chain(["sleep 600"]),
        );
        let tmux_env = server.tmux_env("vscode:");
        /*
         * The status #() command is irrelevant to hook reconciliation. Keep it inert so
         * no scheduler event can hide a failed single-event convergence assertion.
         */
        let home = LoaderHome::new(&workspace, Scheduler::Inert);
        home.link_renderer();
        home.adopt(&server);
        server.run(["set", "-g", "@GHC_SL_MODE", "02"]);
        server.run(["set", "-g", "@GHC_SL_ROWS", "auto"]);
        home.load(&tmux_env);
        Self {
            workspace,
            server,
            home,
        }
    }

    fn attach(&self, session: &str, width: u16) -> TerminalClient {
        TerminalClient::attach(&self.server, &self.workspace, session, width, 40)
    }

    /// `status|layout|render-key` of `session`.
    fn session_state(&self, session: &str) -> String {
        let sessions = self.server.run([
            "list-sessions",
            "-F",
            "#{session_name}|#{status}|#{@GHC_SL_LAYOUT}|#{@GHC_SL_RENDER_KEY}",
        ]);
        sessions
            .lines()
            .find_map(|line| line.strip_prefix(&format!("{session}|")))
            .unwrap_or_default()
            .to_string()
    }

    /// Waits until `session` shows `status` and `layout` with some render key.
    fn wait_for_layout(&self, session: &str, status: &str, layout: &str) {
        let prefix = format!("{status}|{layout}|");
        wait_for_match(
            &format!("session {session} to converge to {prefix}<render-key>"),
            || self.session_state(session),
            |state| state.len() > prefix.len() && state.starts_with(&prefix),
        );
    }

    fn render_key(&self, session: &str) -> String {
        let state = self.session_state(session);
        state.rsplit('|').next().unwrap_or_default().to_string()
    }

    fn unset_hooks(&self, hooks: &[&str]) {
        for hook in hooks {
            self.server.run(["set-hook", "-gu", hook]);
        }
    }

    /// Clients on `vscode` at 220 columns and `other` at 80, with both layouts converged.
    fn attach_wide_and_narrow(&self) -> (TerminalClient, TerminalClient) {
        let wide = self.attach("vscode", 220);
        let narrow = self.attach("other", 80);
        wait_for_clients(&self.server, 2);
        self.wait_for_layout("vscode", "on", "02:wide");
        self.wait_for_layout("other", "2", "02:narrow");
        (wide, narrow)
    }
}

#[test]
fn the_loader_installs_failure_isolated_background_hooks() {
    let fixture = HookFixture::new("hooks-installed");
    let renderer = fixture.home.renderer_path().display().to_string();
    let hooks = [
        ("client-attached[40]", "client-resized"),
        ("client-detached[40]", "client-resized"),
        ("client-resized[40]", "client-resized"),
        ("client-session-changed[40]", "session-changed"),
        ("session-created[40]", "session-created"),
        ("session-closed[40]", "session-closed"),
        ("session-renamed[40]", "session-renamed"),
    ];
    for (hook, event) in hooks {
        let command = fixture.server.run(["show-hooks", "-g", hook]);
        assert!(
            command.contains("run-shell -b")
                && command.contains(&format!("{renderer} apply {event}"))
                && command.contains(">/dev/null 2>&1 || true"),
            "hook {hook} is not the expected failure-isolated background renderer: {command}"
        );
    }
    assert!(
        !fixture
            .server
            .run(["show-hooks", "-g"])
            .contains("theme-loaded"),
        "the theme-loaded bootstrap must stay outside the asynchronous hook set"
    );
}

#[test]
fn each_session_layout_follows_its_attached_widths() {
    let fixture = HookFixture::new("hooks-layouts");
    let _clients = fixture.attach_wide_and_narrow();
}

#[test]
fn a_slow_failing_background_render_neither_blocks_hooks_nor_enters_view_mode() {
    let fixture = HookFixture::new("hooks-background");
    let (_wide, narrow) = fixture.attach_wide_and_narrow();

    /*
     * The delayed shim covers queue ordering while the real renderer beneath it
     * covers re-entrant tmux calls and convergence.
     */
    let renderer = fixture.home.renderer_path();
    let marker = |suffix: &str| PathBuf::from(format!("{}.{suffix}", renderer.display()));
    fs::rename(&renderer, marker("real")).expect("set the real renderer aside");
    write_executable(&renderer, SLOW_FAILING_RENDERER);
    fixture.server.run([
        "set-hook",
        "-g",
        "client-session-changed[50]",
        "set -g @GHC_CLIENT_HOOK_AFTER background-reached",
    ]);
    fixture
        .server
        .output(["set", "-gu", "@GHC_CLIENT_HOOK_AFTER"]);
    fixture
        .server
        .run(["switch-client", "-c", narrow.name(), "-t", "vscode"]);

    // The following hook runs while the background renderer still sleeps.
    let deadline = Instant::now() + Duration::from_millis(500);
    while fixture
        .server
        .run(["show", "-gqv", "@GHC_CLIENT_HOOK_AFTER"])
        != "background-reached"
    {
        assert!(
            Instant::now() < deadline,
            "the hook after the renderer hook did not run while the renderer was delayed"
        );
        thread::sleep(Duration::from_millis(20));
    }
    wait_for_file(&marker("started"));
    assert!(
        !marker("before-real").exists(),
        "the background renderer completed its two-second delay before the following hook ran"
    );

    /*
     * Restore the real path atomically for later events. Replacing the directory
     * entry keeps the running shell on the shim inode; truncating it in place could
     * make that shell lose the remaining exec line after its sleep.
     */
    let restored = marker("restored");
    fs::copy(marker("real"), &restored).expect("copy the real renderer");
    fs::rename(&restored, &renderer).expect("restore the real renderer");
    fixture
        .server
        .run(["set-hook", "-gu", "client-session-changed[50]"]);
    wait_for_file(&marker("exit"));
    assert_eq!(
        fs::read_to_string(marker("exit"))
            .expect("read exit marker")
            .trim(),
        "23",
        "the fault renderer did not exercise the expected exit 23"
    );
    let pid = fs::read_to_string(marker("pid")).expect("read pid marker");
    let pid = pid.trim();
    wait_for_value("the fault renderer to exit", false, || signal(pid, "-0"));
    fixture.wait_for_layout("vscode", "2", "02:narrow");

    /*
     * The renderer exits just before its outer `sh -c` wrapper. Keep observing long
     * enough for a delayed job-completion callback to expose any view-mode failure.
     */
    for _ in 0..50 {
        let panes = fixture.server.run([
            "list-panes",
            "-a",
            "-F",
            "#{pane_id}|#{pane_in_mode}|#{pane_mode}",
        ]);
        for pane in panes.lines() {
            let fields: Vec<&str> = pane.split('|').collect();
            assert_eq!(
                fields[1], "0",
                "the background renderer failure put {} into {}",
                fields[0], fields[2]
            );
        }
        thread::sleep(Duration::from_millis(20));
    }
}

#[test]
fn client_detached_alone_widens_the_remaining_session() {
    /*
     * client-detached must survive destruction of its triggering client and widen the
     * remaining session from the authoritative attached-width set. Remove the
     * resize/session-change fallbacks so only the dedicated detach hook can do it.
     */
    let fixture = HookFixture::new("hooks-detached");
    let (_wide, narrow) = fixture.attach_wide_and_narrow();
    fixture
        .server
        .run(["switch-client", "-c", narrow.name(), "-t", "vscode"]);
    fixture.wait_for_layout("vscode", "2", "02:narrow");
    fixture.unset_hooks(&["client-resized[40]", "client-session-changed[40]"]);
    fixture.server.run(["detach-client", "-t", narrow.name()]);
    wait_for_clients(&fixture.server, 1);
    fixture.wait_for_layout("vscode", "on", "02:wide");
}

#[test]
fn client_attached_alone_narrows_its_session() {
    /*
     * A direct attach is not guaranteed to emit client-session-changed. The dedicated
     * client-attached hook must narrow the target without another event. The other
     * hooks an attach fires go before the first attach, so none of their renders can
     * still be in flight and do the narrowing instead.
     */
    let fixture = HookFixture::new("hooks-attached");
    fixture.unset_hooks(&["client-resized[40]", "client-session-changed[40]"]);
    let _wide = fixture.attach("vscode", 220);
    fixture.wait_for_layout("vscode", "on", "02:wide");
    let narrow = fixture.attach("vscode", 80);
    wait_for_clients(&fixture.server, 2);
    fixture.wait_for_layout("vscode", "2", "02:narrow");
    fixture.server.run(["detach-client", "-t", narrow.name()]);
    wait_for_clients(&fixture.server, 1);
    fixture.wait_for_layout("vscode", "on", "02:wide");
}

#[test]
fn session_closed_rerenders_the_surviving_sessions() {
    /*
     * Isolate session-closed as the only renderer notification, then prove its
     * server-wide background job survives destruction of its source. The client
     * attaches after every other hook is gone, so no render is in flight when the
     * session closes.
     */
    let fixture = HookFixture::new("hooks-closed");
    fixture.unset_hooks(&[
        "client-attached[40]",
        "client-detached[40]",
        "client-resized[40]",
        "client-session-changed[40]",
        "session-created[40]",
        "session-renamed[40]",
    ]);
    let _wide = fixture.attach("vscode", 220);
    let key_before_close = fixture.render_key("vscode");
    fixture.server.run(["kill-session", "-t", "other"]);
    wait_for_match(
        "the vscode render key to change after session close",
        || fixture.render_key("vscode"),
        |key| !key.is_empty() && key != key_before_close,
    );
    fixture.wait_for_layout("vscode", "on", "02:wide");
}
