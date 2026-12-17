/*!
 * A destroyed session hands its clients to the most recently active session. The
 * session policy from tmux.conf must move a displaced client off status-off agent
 * and popup sessions, while explicit attaches and switches into them stay put.
 */

use std::fs;
use std::thread;
use std::time::{Duration, Instant};

use crate::common::{TerminalClient, TmuxHome, TmuxServer, Workspace, repo_dir};

#[test]
fn displaced_clients_leave_hidden_sessions() {
    let workspace = Workspace::new("landing");
    let home = TmuxHome::new(&workspace, "home");
    home.install_script("leave-hidden-session.sh");
    let config = fs::read_to_string(repo_dir().join("tmux.conf")).expect("read tmux.conf");
    let hooks = &config[config.find("## Hooks").expect("hooks section")
        ..config.find("## Keymaps").expect("keymaps section")];
    let hooks_path = workspace.join("hooks.conf");
    fs::write(&hooks_path, hooks).expect("write hooks");

    let server = TmuxServer::new(&workspace, "tmux");
    server.run(
        "new-session -d -s main -x 120 -y 40"
            .split_whitespace()
            .chain(["sleep 600"]),
    );
    server.run([
        "set-environment",
        "-g",
        "HOME",
        home.path().to_str().expect("home"),
    ]);
    server.run(["set", "-g", "detach-on-destroy", "off"]);
    server.run(["source-file", hooks_path.to_str().expect("hooks path")]);
    for name in ["other", "claude-abc"] {
        server.run(["new-session", "-d", "-s", name, "sleep 600"]);
    }
    let main_client = TerminalClient::attach(&server, &workspace, "main", 120, 40);
    // Only clients older than the attach window count as displaced.
    thread::sleep(Duration::from_millis(2200));

    let agent_client = TerminalClient::attach(&server, &workspace, "claude-abc", 120, 40);
    settle(
        &server,
        &agent_client,
        "claude-abc",
        "an explicit attach to an agent session",
    );
    server.run([
        "switch-client",
        "-c",
        main_client.name(),
        "-t",
        "claude-abc",
    ]);
    settle(
        &server,
        &main_client,
        "claude-abc",
        "an explicit switch into an agent session",
    );
    server.run(["switch-client", "-c", main_client.name(), "-t", "main"]);
    settle(&server, &main_client, "main", "a switch back to main");

    /*
     * The agent session is now more recently active than `other`, so tmux moves the
     * main client there when main closes; the policy moves it on to `other`.
     */
    server.run(["kill-session", "-t", "main"]);
    settle(
        &server,
        &main_client,
        "other",
        "a client displaced onto an agent session",
    );
    settle(
        &server,
        &agent_client,
        "claude-abc",
        "an agent client unrelated to the destroyed session",
    );

    // With no visible session left, the displaced client stays where tmux put it.
    server.run(["kill-session", "-t", "other"]);
    settle(
        &server,
        &main_client,
        "claude-abc",
        "a displaced client without a visible session",
    );
}

/**
 * Asserts where `client` ends up. The policy runs as a background job after its
 * hook fires, so a correct position is held for a while before it counts.
 */
fn settle(server: &TmuxServer, client: &TerminalClient, expected: &str, description: &str) {
    let session = || server.format(client.name(), "#{session_name}");
    let deadline = Instant::now() + Duration::from_secs(2);
    while session() != expected && Instant::now() < deadline {
        thread::sleep(Duration::from_millis(50));
    }
    thread::sleep(Duration::from_millis(500));
    assert_eq!(session(), expected, "{description}");
}
