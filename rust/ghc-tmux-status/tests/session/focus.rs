/*!
 * The renderer's `session focus` finds the current session through the last
 * navigation record, which can end in spaces that belong to a session name.
 */

use crate::common::{
    BoundedCommand, ControlClient, TmuxServer, Workspace, outside_tmux, renderer_binary,
    wait_for_value,
};
use crate::support::assert_silent_success;

#[test]
fn focus_leaves_a_session_whose_name_ends_in_spaces() {
    let workspace = Workspace::new("focus-spaced");
    let server = TmuxServer::new(&workspace, "tmux");
    server.run(
        "new-session -d -s alpha"
            .split_whitespace()
            .chain(["/bin/sleep 60"]),
    );
    let spaced_pane = server.run(
        "new-session -dP -F #{pane_id} -s"
            .split_whitespace()
            .chain(["zeta  ", "/bin/sleep 60"]),
    );
    let _client = ControlClient::attach(&server, &spaced_pane);
    let session_of_client = || server.run(["list-clients", "-F", "#{session_name}"]);
    wait_for_value(
        "the client in the spaced session",
        "zeta  ".to_string(),
        session_of_client,
    );

    let output = outside_tmux(renderer_binary())
        .args(["session", "focus", "prev"])
        .env("TMUX", server.tmux_env(&spaced_pane))
        .env("TMUX_PANE", &spaced_pane)
        .bounded_output();
    assert_silent_success(&output, "focus from the spaced session");
    assert_eq!(
        session_of_client(),
        "alpha",
        "trailing spaces prevented focusing the previous session"
    );
}
