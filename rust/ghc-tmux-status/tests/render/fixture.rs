/*!
 * A status02 server driven by manual renderer applies. Its HOME holds an inert
 * scheduler driver, so status jobs never run the developer's deployed one.
 */

use std::process::Command;

use crate::common::{
    BoundedCommand, TmuxHome, TmuxServer, Workspace, assert_success, load_status02, outside_tmux,
    renderer_binary, text, write_executable,
};

pub struct RenderFixture {
    // Declared before the workspace: the server must be killed while its socket exists.
    pub server: TmuxServer,
    pub home: TmuxHome,
    _workspace: Workspace,
}

impl RenderFixture {
    pub fn new(name: &str) -> Self {
        let workspace = Workspace::new(name);
        let home = TmuxHome::new(&workspace, "home");
        write_executable(
            &home.script_path("status-scheduler.sh"),
            "#!/bin/sh\nexit 0\n",
        );
        let server = TmuxServer::new(&workspace, "tmux");
        Self {
            server,
            home,
            _workspace: workspace,
        }
    }

    /**
     * Creates a detached session running `command` and returns its id. The first
     * call starts the server, which takes HOME from this process.
     */
    pub fn new_session(&self, name: &str, size: Option<(u16, u16)>, command: &[&str]) -> String {
        let mut args: Vec<String> = ["new-session", "-d", "-s", name].map(String::from).to_vec();
        if let Some((width, height)) = size {
            args.extend([
                "-x".into(),
                width.to_string(),
                "-y".into(),
                height.to_string(),
            ]);
        }
        args.extend(["-P", "-F", "#{session_id}"].map(String::from));
        args.extend(command.iter().map(|arg| arg.to_string()));
        let output = self
            .server
            .command()
            .env("HOME", self.home.path())
            .args(&args)
            .bounded_output();
        assert_success(&output, &format!("new-session {name:?}"));
        text(&output.stdout)
    }

    /// Loads the status02 configuration with the dark theme and a current scheduler generation.
    pub fn load_status02(&self) {
        load_status02(&self.server, "theme/scheme/vsc-dark-modern.tmux.conf");
        self.server
            .run(["set-option", "-s", "@GHC_SL_SCHED_GEN", "1"]);
    }

    /// The renderer, run as a process of this server would run it.
    pub fn renderer(&self, args: &[&str]) -> Command {
        let tmux_env = self
            .server
            .run(["display-message", "-p", "#{socket_path},#{pid},0"]);
        let mut command = outside_tmux(renderer_binary());
        command
            .args(args)
            .env("HOME", self.home.path())
            .env("TMUX", tmux_env);
        command
    }

    /// Runs a guarded manual apply, which must succeed.
    pub fn apply(&self) {
        let output = self.renderer(&["apply", "manual-apply"]).bounded_output();
        assert_success(&output, "apply");
    }

    /**
     * Expands `format` for `client` against `target`, as `display-message -p` does.
     *
     * tmux stops expanding a format after 100 ms of wall time (`FORMAT_TIME_LIMIT`,
     * tmux 3.7+) and returns what it has so far, still successfully. A loaded machine
     * can starve the server past that budget, so the expansion carries an end marker
     * and is repeated while the marker is missing; a format cut short every time
     * still fails.
     */
    pub fn expand(&self, client: &str, target: &str, format: &str) -> String {
        const END: &str = "<ghc-expansion-end>";
        const ATTEMPTS: usize = 5;
        let marked = format!("{format}#{{l:{END}}}");
        for _ in 0..ATTEMPTS {
            let expanded =
                self.server
                    .run(["display-message", "-p", "-c", client, "-t", target, &marked]);
            if let Some(complete) = expanded.strip_suffix(END) {
                return complete.to_string();
            }
        }
        panic!("tmux cut all {ATTEMPTS} expansions of {format:?} short");
    }
}
