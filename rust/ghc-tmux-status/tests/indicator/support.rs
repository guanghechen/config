/*!
 * A server loaded with the indicator formats, the session-state sampler, and the
 * stand-ins that put agents in a pane's foreground.
 */

use std::fs;
use std::hash::{DefaultHasher, Hash, Hasher};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::OnceLock;

use crate::common::{
    BoundedCommand, TmuxServer, Workspace, bounded_wait, load_status02, outside_tmux, repo_dir,
    terminal_title_format, wait_for_value,
};

pub const WINDOW_PREFIX: &str = "#{E:@GHC_WINDOW_PREFIX_FMT}";
pub const PANE_RUNNING: &str = "#{E:@GHC_PANE_RUNNING_FMT}";
pub const PANE_WAITING: &str = "#{E:@GHC_PANE_WAITING_FMT}";
pub const PANE_BORDER_STATE: &str = "#{E:@GHC_PANE_BORDER_STATE_FMT}";
pub const SESSION_LIVE_STATE: &str = "#{E:@GHC_SESSION_LIVE_STATE_FMT}";
pub const SESSION_SAMPLED_STATE: &str = "#{E:@GHC_SESSION_SAMPLED_STATE_FMT}";
/// The session spinner as a session item draws it, cut to its two columns.
pub const SESSION_RUNNING_PREFIX: &str = "#{=2:#{E:@GHC_SESSION_RUNNING_PREFIX_FMT}}";

/**
 * Sessions `alpha` and `beta`, each with a `main` window, and the theme, indicator
 * formats and terminal title of the real config. The sampler is active in status02,
 * so session items and the terminal title read sampled states.
 */
pub struct IndicatorFixture {
    pub workspace: Workspace,
    pub server: TmuxServer,
    pub beta_pane: String,
    pub alpha_id: String,
    pub beta_id: String,
    tmux_env: String,
}

impl IndicatorFixture {
    pub fn new(name: &str) -> Self {
        let workspace = Workspace::new(name);
        let server = TmuxServer::new(&workspace, "tmux");
        server.run("new-session -d -s alpha -n main".split_whitespace());
        let beta_pane =
            server.run("new-session -dP -F #{pane_id} -s beta -n main".split_whitespace());
        load_status02(&server, "theme/scheme/catppuccin-mocha.tmux.conf");
        server.run([
            "set-option",
            "-g",
            "set-titles-string",
            &terminal_title_format(),
        ]);
        let tmux_env = server.tmux_env("alpha");
        let alpha_id = server.format("alpha", "#{session_id}");
        let beta_id = server.format("beta", "#{session_id}");
        Self {
            workspace,
            server,
            beta_pane,
            alpha_id,
            beta_id,
            tmux_env,
        }
    }

    pub fn format(&self, target: &str, format: &str) -> String {
        self.server.format(target, format)
    }

    pub fn global_option(&self, name: &str) -> String {
        self.server.run(["show-option", "-gqv", name])
    }

    pub fn session_states(&self) -> String {
        self.server
            .run(["show-option", "-sqv", "@GHC_SL_SESSION_STATES"])
    }

    pub fn set_title(&self, pane: &str, title: &str) {
        self.server.run(["select-pane", "-t", pane, "-T", title]);
    }

    /**
     * Samples session states as one scheduler tick does. No scheduler generation
     * is set, so the driver publishes itself and never starts a renderer; HOME and
     * TMPDIR point into the workspace to keep the tick off the developer's files.
     */
    pub fn publish_session_states(&self) {
        let status = outside_tmux(repo_dir().join("script/status-scheduler.sh"))
            .env("TMUX", &self.tmux_env)
            .env("HOME", self.workspace.path())
            .env("TMPDIR", self.workspace.path())
            .env("GHC_TMUX_STATUS_DRIVER_DELAY_SECONDS", "0")
            .env("GHC_TMUX_STATUS_SESSION_STATE_TTL_SECONDS", "12")
            .stdout(Stdio::null())
            .bounded_status();
        assert!(status.success(), "the status scheduler failed: {status:?}");
    }

    /// 1 while the sampled states hold `state` (R, G, W or B) for `session_id`.
    pub fn membership(&self, state: char, session_id: &str) -> String {
        format!("#{{m:*|{state}{session_id}|*,#{{@GHC_SL_SESSION_STATES}}}}")
    }

    /// 1 while the active sampler reports `session_id` running.
    pub fn running(&self, session_id: &str) -> String {
        let membership = self.membership('R', session_id);
        format!("#{{&&:#{{==:#{{@GHC_SL_SCHED_ACTIVE}},1}},{membership}}}")
    }

    /// The spinner a running session's item shows, or nothing.
    pub fn running_prefix(&self, session_id: &str) -> String {
        let running = self.running(session_id);
        format!("#{{?{running},{SESSION_RUNNING_PREFIX},}}")
    }

    /// The state prefix of beta's session item: spinner, background, wait and bell, as sampled.
    pub fn beta_item_prefix(&self) -> String {
        let background = self.global_option("@GHC_SYM_PANE_BACKGROUND");
        let wait = self.global_option("@GHC_SYM_PANE_WAIT");
        let bell = self.global_option("@GHC_SYM_WIN_BELL");
        [
            "#{?#{==:#{@GHC_SL_SCHED_ACTIVE},1},",
            "#{?",
            &self.membership('R', &self.beta_id),
            ",",
            SESSION_RUNNING_PREFIX,
            ",}",
            "#{?",
            &self.membership('G', &self.beta_id),
            ", ",
            &background,
            ",}",
            "#{?",
            &self.membership('W', &self.beta_id),
            ", ",
            &wait,
            ",}",
            "#{?",
            &self.membership('B', &self.beta_id),
            ", ",
            &bell,
            ",}",
            ",}",
        ]
        .concat()
    }

    pub fn wait_for_pb_state(&self, pane: &str, expected: &str) {
        wait_for_value(
            &format!("progress state of {pane}"),
            expected.to_string(),
            || self.format(pane, "#{pane_pb_state}"),
        );
    }

    pub fn wait_for_window_bell(&self, window: &str) {
        wait_for_value(&format!("a bell in {window}"), "1".to_string(), || {
            self.format(window, "#{window_bell_flag}")
        });
    }

    pub fn wait_for_foreground(&self, pane: &str, command: &str) {
        wait_for_value(
            &format!("{command} in the foreground of {pane}"),
            command.to_string(),
            || self.format(pane, "#{pane_current_command}"),
        );
    }

    /**
     * An interactive bash pane in `alpha`. An empty HOME keeps the user's startup
     * files out of the login shell.
     */
    pub fn shell_pane(&self) -> String {
        let shell_home = self.workspace.join("shell-home");
        fs::create_dir_all(&shell_home).expect("create shell home");
        self.server
            .run(["set-option", "-g", "default-shell", "/bin/bash"]);
        self.server.run([
            "set-environment",
            "-g",
            "HOME",
            shell_home.to_str().expect("shell home"),
        ]);
        self.server.run([
            "set-environment",
            "-g",
            "BASH_SILENCE_DEPRECATION_WARNING",
            "1",
        ]);
        let pane = self
            .server
            .run("new-window -dP -F #{pane_id} -t alpha -n shell".split_whitespace());
        self.wait_for_foreground(&pane, "bash");
        pane
    }

    /// Types `command` into `pane` and presses Enter.
    pub fn type_command(&self, pane: &str, command: &str) {
        self.server.run(["send-keys", "-t", pane, command, "Enter"]);
    }

    /**
     * Installs the stand-in agent as `dir/name`. pane_current_command follows the
     * executable's real name, so each name is a copy rather than a link.
     */
    pub fn agent(&self, dir: &str, name: &str) -> PathBuf {
        let path = self.workspace.join(dir).join(name);
        fs::create_dir_all(path.parent().expect("agent dir")).expect("create agent dir");
        fs::copy(fake_agent(), &path).expect("install agent");
        path
    }
}

/**
 * A stand-in agent: it sets the terminal title to its optional second argument,
 * reports the OSC 9;4 state given as its first, and exits two seconds later without
 * clearing it.
 */
const FAKE_AGENT_SOURCE: &str = r#"use std::io::Write;
fn main() {
    let mut args = std::env::args().skip(1);
    let state = args.next();
    if let Some(title) = args.next() {
        print!("\x1b]0;{title}\x07");
    }
    if let Some(state) = state {
        print!("\x1b]9;4;{state}\x07");
    }
    std::io::stdout().flush().unwrap();
    std::thread::sleep(std::time::Duration::from_secs(2));
}
"#;

/**
 * The stand-in agent, compiled once per source revision. macOS kills copies of
 * system binaries, so the stand-in is built rather than copied from one. The build
 * lands under a temporary name and is renamed into place, so concurrent test
 * processes never run a partial binary.
 */
fn fake_agent() -> &'static Path {
    static AGENT: OnceLock<PathBuf> = OnceLock::new();
    AGENT.get_or_init(|| {
        let mut hasher = DefaultHasher::new();
        FAKE_AGENT_SOURCE.hash(&mut hasher);
        let dir = Path::new(env!("CARGO_TARGET_TMPDIR"));
        let path = dir.join(format!("indicator-agent-{:016x}", hasher.finish()));
        if path.is_file() {
            return path;
        }
        let staged = dir.join(format!("indicator-agent.{}.tmp", std::process::id()));
        let mut rustc = Command::new("rustc")
            .arg("-o")
            .arg(&staged)
            .arg("-")
            .stdin(Stdio::piped())
            .spawn()
            .expect("spawn rustc");
        rustc
            .stdin
            .take()
            .expect("rustc stdin")
            .write_all(FAKE_AGENT_SOURCE.as_bytes())
            .expect("write agent source");
        let status = bounded_wait(&mut rustc, "rustc");
        assert!(
            status.success(),
            "building the stand-in agent failed: {status:?}"
        );
        fs::rename(&staged, &path).expect("publish the stand-in agent");
        path
    })
}

/// Drops `#[...]` style directives, leaving what an item draws.
pub fn strip_styles(text: &str) -> String {
    let mut plain = String::with_capacity(text.len());
    let mut rest = text;
    while let Some(start) = rest.find("#[") {
        plain.push_str(&rest[..start]);
        match rest[start..].find(']') {
            Some(end) => rest = &rest[start + end + 1..],
            None => {
                rest = &rest[start..];
                break;
            }
        }
    }
    plain.push_str(rest);
    plain
}

/// The session spinner shows either animation frame, padded by one column.
pub fn assert_spinner_prefix(value: &str, context: &str) {
    assert!(
        [" ⠋", " ⠴"].contains(&value),
        "{context}: expected a padded session spinner, got {value:?}"
    );
}

/// A padded session spinner in either frame, then `rest`.
pub fn assert_spinner_then(value: &str, rest: &str, context: &str) {
    assert!(
        value == format!(" ⠋ {rest}") || value == format!(" ⠴ {rest}"),
        "{context}: expected a padded session spinner before {rest:?}, got {value:?}"
    );
}

/// A session spinner in either frame leading a terminal title.
pub fn assert_spinner_title(value: &str, title: &str, context: &str) {
    assert!(
        value == format!("⠋ {title}") || value == format!("⠴ {title}"),
        "{context}: expected a session spinner before {title:?}, got {value:?}"
    );
}

pub fn assert_contains(value: &str, expected: &str, context: &str) {
    assert!(
        value.contains(expected),
        "{context}: expected {value:?} to contain {expected:?}"
    );
}

pub fn assert_not_contains(value: &str, rejected: &str, context: &str) {
    assert!(
        !value.contains(rejected),
        "{context}: expected {value:?} not to contain {rejected:?}"
    );
}

/**
 * A window item as drawn: `#{T:...}` expands the item's own option, and styles are
 * dropped unless `raw`.
 */
pub fn item(fixture: &IndicatorFixture, window: &str, option: &str) -> String {
    strip_styles(&raw_item(fixture, window, option))
}

pub fn raw_item(fixture: &IndicatorFixture, window: &str, option: &str) -> String {
    fixture.format(window, &format!("#{{T:{option}}}"))
}

/// Records bells from every window as session alerts.
pub fn monitor_bells(fixture: &IndicatorFixture) {
    fixture
        .server
        .run(["set-window-option", "-g", "monitor-bell", "on"]);
    fixture
        .server
        .run(["set-option", "-g", "bell-action", "any"]);
}

/// A styled decorator as the theme draws it, expanded in `window`.
pub fn decorator_style(
    fixture: &IndicatorFixture,
    window: &str,
    fg: &str,
    bg: &str,
    symbol: &str,
) -> String {
    fixture.format(
        window,
        &format!("#[fg=#{{{fg}}},bg=#{{{bg}}},reverse,bold]#{{{symbol}}}"),
    )
}
