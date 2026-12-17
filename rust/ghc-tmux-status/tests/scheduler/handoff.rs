/*!
 * Session-state publication between the status driver and the renderer, on a
 * server with the real variable and theme formats. A sample expires through a
 * delayed timer that may clear only its own sample. With a valid lifecycle the
 * driver hands its publication to the renderer, which carries it in the tick's
 * first mutation queue while the driver only reads the scheduler snapshot.
 *
 * Fake renderers model each side of the handoff: a normal exit without an
 * acknowledgement hands publication back to the driver, an acknowledgement
 * transfers it for good, an unreadable one proves neither so nothing repeats it,
 * and an abnormal exit keeps the generation fence and never falls back.
 */

use std::fs;
use std::path::PathBuf;
use std::process::Stdio;
use std::thread;
use std::time::{Duration, Instant};

use crate::common::{
    BoundedCommand, TmuxHome, TmuxServer, Workspace, load_status02, outside_tmux, repo_dir,
    terminal_title_format, wait_for_value, write_executable,
};
use crate::support::{ACTIVE, GENERATION, HEARTBEAT, METRIC, RecordingTmux, SESSION_STATES};

/// A publication call, whatever its expiry.
const PUBLICATION: &str = "run-shell -bC -d ";
const RUNNING_PREFIX: &str = "#{=2:#{E:@GHC_SESSION_RUNNING_PREFIX_FMT}}";

/// Sessions alpha and beta (window `main` each), status02 with an active lifecycle.
struct HandoffFixture {
    server: TmuxServer,
    proxy: RecordingTmux,
    /// A HOME without a renderer: the driver publishes on its own.
    plain_home: TmuxHome,
    /// A HOME with the freshly built renderer deployed.
    renderer_home: TmuxHome,
    lock_dir: PathBuf,
    tmux_env: String,
    alpha_id: String,
    workspace: Workspace,
}

impl HandoffFixture {
    fn new(name: &str) -> Self {
        let workspace = Workspace::new(name);
        let server = TmuxServer::new(&workspace, "tmux");
        server.run("new-session -d -s alpha -n main".split_whitespace());
        server.run("new-session -d -s beta -n main".split_whitespace());
        load_status02(&server, "theme/scheme/catppuccin-mocha.tmux.conf");
        server.run([
            "set-option",
            "-g",
            "set-titles-string",
            &terminal_title_format(),
        ]);

        let renderer_home = TmuxHome::new(&workspace, "renderer-home");
        renderer_home.link_renderer();
        let lock_dir = workspace.join("locks");
        fs::create_dir(&lock_dir).expect("create lock dir");
        Self {
            proxy: RecordingTmux::new(&workspace, "bin"),
            plain_home: TmuxHome::new(&workspace, "plain-home"),
            renderer_home,
            lock_dir,
            tmux_env: server.tmux_env("alpha"),
            alpha_id: server.format("alpha", "#{session_id}"),
            server,
            workspace,
        }
    }

    /// Whether alpha is sampled as running while the lifecycle is active.
    fn running_format(&self) -> String {
        format!(
            "#{{&&:#{{==:#{{{ACTIVE}}},1}},#{{m:*|R{}|*,#{{{SESSION_STATES}}}}}}}",
            self.alpha_id
        )
    }

    /// Alpha's session-item spinner, present only while it is sampled as running.
    fn running_prefix(&self) -> String {
        format!("#{{?{},{RUNNING_PREFIX},}}", self.running_format())
    }

    fn running_marker(&self) -> String {
        format!("|R{}|", self.alpha_id)
    }

    fn states(&self) -> String {
        self.server.run(["show-option", "-sqv", SESSION_STATES])
    }

    fn set_alpha_title(&self, title: &str) {
        self.server
            .run(["select-pane", "-t", "alpha:main", "-T", title]);
    }

    fn driver(&self, home: &TmuxHome) -> std::process::Command {
        let mut command = outside_tmux(repo_dir().join("script/status-scheduler.sh"));
        command
            .env("TMUX", &self.tmux_env)
            .env("HOME", home.path())
            .env("TMPDIR", &self.lock_dir)
            .env("GHC_TMUX_STATUS_DRIVER_DELAY_SECONDS", "0")
            .stdin(Stdio::null())
            .stdout(Stdio::null());
        command
    }

    /// A driver tick before the lifecycle has a generation: it publishes on its own.
    fn publish(&self, ttl_seconds: &str) {
        let status = self
            .driver(&self.plain_home)
            .env("GHC_TMUX_STATUS_SESSION_STATE_TTL_SECONDS", ttl_seconds)
            .bounded_status();
        assert!(status.success(), "the driver failed: {status:?}");
    }

    /// A driver tick through the recording proxy with `home`'s renderer deployed.
    fn publish_through_driver(&self, home: &TmuxHome, env: &[(&str, &str)]) {
        self.proxy.clear();
        let mut command = self.driver(home);
        command.envs(env.iter().copied());
        self.proxy.apply(&mut command);
        let status = command.bounded_status();
        assert!(status.success(), "the driver failed: {status:?}");
    }

    /// Activates generation 9 with alpha running and lets the real renderer publish.
    fn publish_owned_tick(&self) -> String {
        self.server.run(["set-option", "-s", ACTIVE, "1"]);
        self.server.run(["set-option", "-s", GENERATION, "9"]);
        self.server
            .run(["set-option", "-s", METRIC, "9:1:9999999999:0"]);
        self.server
            .run(["set-option", "-s", HEARTBEAT, "9:1:9999999999:0"]);
        self.set_alpha_title("⠴ renderer-owned");
        self.publish_through_driver(&self.renderer_home, &[]);
        self.states()
    }

    fn fake_renderer_home(&self, name: &str, body: &str) -> TmuxHome {
        let home = TmuxHome::new(&self.workspace, &format!("renderer-{name}"));
        write_executable(&home.renderer_path(), &format!("#!/bin/sh\n{body}\n"));
        home
    }

    fn driver_publications(&self) -> usize {
        self.proxy.count("bash", PUBLICATION)
    }
}

#[test]
fn a_delayed_expiry_clears_only_its_own_sample() {
    /*
     * The TTLs order the timers as the shell-era test did (first sample 0.3 s, refresh
     * 0.8 s), scaled so that each check keeps over a second of slack on a loaded
     * machine: the first sample must still be live when it is read.
     */
    let handoff = HandoffFixture::new("handoff-expiry");
    handoff.set_alpha_title("⠴ expiring");
    handoff.publish("1");
    assert_eq!(
        handoff.server.format("alpha", &handoff.running_format()),
        "1",
        "the running session was not sampled"
    );
    let old_sample = handoff.states();
    thread::sleep(Duration::from_millis(100));
    handoff.publish("2.5");
    let refreshed_at = Instant::now();
    let refreshed_sample = handoff.states();
    assert_ne!(
        old_sample, refreshed_sample,
        "the running-session sample token did not refresh"
    );
    // The first sample's 1 s timer fires in this window; the refreshed sample must survive it.
    thread::sleep(Duration::from_millis(1100));
    assert_eq!(
        handoff.states(),
        refreshed_sample,
        "the old delayed timer cleared the refreshed sample"
    );
    wait_for_value("the refreshed sample to expire", String::new(), || {
        handoff.states()
    });
    assert!(
        refreshed_at.elapsed() < Duration::from_secs(4),
        "the refreshed sample outlived its 2.5 s expiry: {:?}",
        refreshed_at.elapsed()
    );
    assert_eq!(
        handoff.server.format("alpha", &handoff.running_prefix()),
        "",
        "an expired sample left the session spinner"
    );
}

#[test]
fn an_inactive_lifecycle_hides_and_clears_sampled_sessions() {
    let handoff = HandoffFixture::new("handoff-inactive");
    handoff.set_alpha_title("⠴ expiring");
    handoff.publish("12");
    let prefix = handoff.server.format("alpha", &handoff.running_prefix());
    assert!(
        prefix == " ⠋" || prefix == " ⠴",
        "expected a padded session spinner, got {prefix:?}"
    );

    handoff.server.run(["set-option", "-s", ACTIVE, "0"]);
    assert_eq!(
        handoff.server.format("alpha", &handoff.running_prefix()),
        "",
        "a fenced scheduler kept the session marker"
    );
    assert_eq!(
        handoff
            .server
            .format("alpha:main", "#{T:set-titles-string}"),
        "⠴ alpha:main",
        "an inactive scheduler did not fall back to live session state in the terminal title"
    );
    handoff.publish("12");
    assert_eq!(
        handoff.states(),
        "",
        "an inactive lifecycle did not clear sampled sessions"
    );
}

#[test]
fn an_owned_tick_hands_its_publication_to_the_renderer() {
    let handoff = HandoffFixture::new("handoff-owned");
    let sample = handoff.publish_owned_tick();
    assert!(
        sample.contains(&handoff.running_marker()),
        "the renderer-owned publication missed alpha: {sample:?}"
    );
    assert_eq!(
        handoff.proxy.count("bash", ""),
        1,
        "the driver made more than its snapshot read on the renderer path"
    );
    assert_eq!(
        handoff.driver_publications(),
        0,
        "the driver published on the renderer path"
    );
    assert_eq!(
        handoff.proxy.count("ghc-tmux-status", PUBLICATION),
        1,
        "the renderer did not publish exactly once for its owned tick"
    );
}

#[test]
fn a_failed_snapshot_read_publishes_from_the_driver() {
    // A failed scheduler snapshot never starts the renderer, so the driver publishes.
    let handoff = HandoffFixture::new("handoff-failed-read");
    let renderer_sample = handoff.publish_owned_tick();
    handoff.publish_through_driver(
        &handoff.renderer_home,
        &[("GHC_TMUX_FAIL_MATCH", "@GHC_SL_HEARTBEAT_SCHED")],
    );
    let driver_sample = handoff.states();
    assert!(
        driver_sample.contains(&handoff.running_marker()),
        "the driver publication after a snapshot failure missed alpha: {driver_sample:?}"
    );
    assert_ne!(
        driver_sample, renderer_sample,
        "the snapshot failure did not refresh the sample"
    );
    assert_eq!(
        handoff.driver_publications(),
        1,
        "the driver did not publish once after the snapshot failure"
    );
    assert_eq!(
        handoff.proxy.count("ghc-tmux-status", ""),
        0,
        "the renderer ran after the snapshot failure"
    );
}

#[test]
fn a_renderer_exit_without_acknowledgement_hands_publication_back() {
    let handoff = HandoffFixture::new("handoff-silent-exit");
    handoff.publish_owned_tick();
    for exit in ["0", "1"] {
        let home = handoff.fake_renderer_home(&format!("silent-{exit}"), &format!("exit {exit}"));
        let before = handoff.states();
        handoff.publish_through_driver(&home, &[]);
        let after = handoff.states();
        assert!(
            after.contains(&handoff.running_marker()),
            "the fallback after a silent renderer exit {exit} missed alpha: {after:?}"
        );
        assert_ne!(
            after, before,
            "a silent renderer exit {exit} did not refresh the sample"
        );
        assert_eq!(
            handoff.driver_publications(),
            1,
            "the driver did not fall back once after a silent renderer exit {exit}"
        );
    }
}

#[test]
fn an_acknowledgement_transfers_publication_for_good() {
    let handoff = HandoffFixture::new("handoff-ack");
    handoff.publish_owned_tick();
    let home =
        handoff.fake_renderer_home("ack-only", "printf '%s\\n' __GHC_SESSION_STATES_V2_TAKEN__");
    let before = handoff.states();
    handoff.publish_through_driver(&home, &[]);
    assert_eq!(
        handoff.states(),
        before,
        "the driver repeated an acknowledged publication"
    );
    assert_eq!(
        handoff.driver_publications(),
        0,
        "the driver published after an acknowledgement"
    );
}

#[test]
fn only_the_exact_acknowledgement_line_transfers_publication() {
    let handoff = HandoffFixture::new("handoff-garbage-ack");
    handoff.publish_owned_tick();
    let home =
        handoff.fake_renderer_home("garbage", "printf '%s\\n' __GHC_SESSION_STATES_V1_TAKEN__");
    handoff.publish_through_driver(&home, &[]);
    assert_eq!(
        handoff.driver_publications(),
        1,
        "the driver did not fall back after an unrecognized acknowledgement"
    );
}

#[test]
fn an_acknowledgement_that_cannot_be_read_publishes_nothing_more() {
    /*
     * An ack that exists but cannot be fully read proves neither handoff outcome, so
     * the driver never repeats a publication the renderer may already have made. The
     * first renderer makes its acknowledged ack file unopenable; the second leaves a
     * partial line.
     */
    let handoff = HandoffFixture::new("handoff-unknown-ack");
    handoff.publish_owned_tick();
    let unreadable = handoff.fake_renderer_home(
        "unreadable-ack",
        r#"printf "%s\n" __GHC_SESSION_STATES_V2_TAKEN__
fields=${TMUX#*,}
chmod 000 "${TMPDIR:-/tmp}/ghc-tmux-status-scheduler-$(id -u)-${fields%%,*}.lock.ack.$PPID" \
  && : >"$GHC_TEST_ACK_BLOCKED""#,
    );
    let partial =
        handoff.fake_renderer_home("partial-ack", "printf '%s' __GHC_SESSION_STATES_V2_TAKEN__");
    let ack_blocked = handoff.workspace.join("ack-blocked");
    let ack_blocked = ack_blocked.to_str().expect("marker path");
    for (name, home) in [("unreadable", &unreadable), ("partial", &partial)] {
        let before = handoff.states();
        handoff.publish_through_driver(home, &[("GHC_TEST_ACK_BLOCKED", ack_blocked)]);
        assert_eq!(
            handoff.states(),
            before,
            "an unknown ({name}) acknowledgement changed the sample"
        );
        assert_eq!(
            handoff.driver_publications(),
            0,
            "the driver published after an unknown ({name}) acknowledgement"
        );
    }
    assert!(
        handoff.workspace.join("ack-blocked").exists(),
        "the unreadable-ack renderer did not block its ack file"
    );
}

#[test]
fn an_abnormal_renderer_exit_keeps_the_generation_fence() {
    let handoff = HandoffFixture::new("handoff-panic");
    handoff.publish_owned_tick();
    let home = handoff.fake_renderer_home("panic", "exit 101");
    handoff.publish_through_driver(&home, &[]);
    assert_eq!(
        handoff.driver_publications(),
        0,
        "the driver published after an abnormal renderer exit"
    );
    assert_eq!(
        handoff.server.run(["show-option", "-sqv", ACTIVE]),
        "0",
        "an abnormal renderer exit did not keep the generation fence"
    );
}
