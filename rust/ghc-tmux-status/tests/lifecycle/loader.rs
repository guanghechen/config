/*!
 * script/load-theme.sh at its real boundary, in an isolated HOME: fenced render
 * revision, generation-CAS scheduler activation, the cold-start fallback, row
 * layouts across reloads, and the fallback when the deployed renderer fails.
 */

use std::fs;

use crate::common::{
    BoundedCommand, TmuxServer, Workspace, assert_success, wait_for_match, write_executable,
};
use crate::support::{LOADER_STATE, LoaderHome, Scheduler, is_active_status02, loaded_lifecycle};

const COLD_START_CONF: &str = r#"set-option -s exit-empty off
run-shell "bash $HOME/.config/tmux/script/load-theme.sh"
"#;

#[test]
fn a_cold_server_falls_back_to_status01_until_its_first_session() {
    /*
     * A fresh tmux server loads its config before the first session exists. The
     * loader must keep status01 as a temporary fallback, then retry exactly when a
     * concrete render context becomes available.
     */
    let workspace = Workspace::new("loader-cold-start");
    let home = LoaderHome::new(&workspace, Scheduler::Real);
    home.link_renderer();
    let config = workspace.join("cold-start.conf");
    fs::write(&config, COLD_START_CONF).expect("write cold-start conf");
    let cold = TmuxServer::new(&workspace, "cold");
    let started = cold
        .command()
        .env("HOME", home.path())
        .arg("-f")
        .arg(&config)
        .arg("start-server")
        .bounded_output();
    assert_success(&started, "starting the cold server");

    assert_eq!(
        cold.run([
            "display-message",
            "-p",
            "#{@GHC_SL_MODE}\t#{@GHC_SL_SCHED_ACTIVE}\t#{status-interval}"
        ]),
        "02\t0\t20",
        "the cold-start loader did not keep its temporary fallback"
    );
    let deferred_hook = cold.run(["show-hooks", "-g", "session-created[40]"]);
    assert!(
        deferred_hook.contains("load-theme.sh"),
        "the cold-start loader did not register its deferred bootstrap hook: {deferred_hook}"
    );

    cold.run(
        "new-session -d -s cold-start -x 120 -y 30"
            .split_whitespace()
            .chain(["sleep 600"]),
    );
    wait_for_match(
        "cold-start status02 to recover after session creation",
        || cold.run(["display-message", "-p", LOADER_STATE]),
        is_active_status02,
    );
    let renderer_hook = cold.run(["show-hooks", "-g", "session-created[40]"]);
    assert!(
        !renderer_hook.contains("load-theme.sh")
            && renderer_hook.contains("ghc-tmux-status apply session-created"),
        "the deferred bootstrap hook did not give way to the renderer hook: {renderer_hook}"
    );
}

#[test]
fn the_loader_activates_status02_on_a_running_server() {
    let (lifecycle, _home) = loaded_lifecycle("loader-converge");
    let state = lifecycle.state(LOADER_STATE);
    assert!(
        is_active_status02(&state),
        "the loader did not converge and activate status02: {state}"
    );
}

#[test]
fn only_a_status01_reload_undoes_a_two_row_session() {
    /*
     * A status02 reload keeps a two-row session at `status 2`: undoing and restoring
     * it resizes every pane twice. Only a status01 target undoes the narrow layout.
     */
    let (lifecycle, home) = loaded_lifecycle("loader-two-row-reload");
    let session_status = || {
        lifecycle
            .server
            .run(["show", "-qv", "-t", "lifecycle", "status"])
    };
    lifecycle
        .server
        .run(["set", "-t", "lifecycle", "status", "2"]);
    home.load(&lifecycle.tmux_env);
    assert_eq!(
        session_status(),
        "2",
        "a status02 reload undid a two-row session layout"
    );
    lifecycle.server.run(["set", "-g", "@GHC_SL_MODE", "01"]);
    home.load(&lifecycle.tmux_env);
    assert_eq!(
        session_status(),
        "on",
        "a status01 reload kept a two-row session layout"
    );
}

#[test]
fn a_renderer_that_fails_its_bootstrap_never_drives_status02() {
    /*
     * A deployed renderer that cannot bootstrap, such as one built for other scripts,
     * never drives status02: the loader falls back to status01 until script/build.mjs
     * deploys a working build.
     */
    let (lifecycle, home) = loaded_lifecycle("loader-failing-renderer");
    fs::rename(
        home.renderer_path(),
        lifecycle.workspace.join("current-renderer"),
    )
    .expect("set the current renderer aside");
    write_executable(&home.renderer_path(), "#!/bin/sh\nexit 1\n");
    home.load(&lifecycle.tmux_env);
    assert_eq!(
        lifecycle.state("#{@GHC_SL_MODE}\t#{@GHC_SL_SCHED_ACTIVE}\t#{status-interval}"),
        "02\t0\t20",
        "the loader ran status02 with a renderer that failed its bootstrap"
    );
}
