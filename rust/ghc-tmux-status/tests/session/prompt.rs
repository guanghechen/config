/*!
 * The new-session and rename-session prompts. command-prompt substitutes only the
 * first `%%`, so typed input must reach every command through the binding itself;
 * the keys travel through a real terminal client.
 */

use std::collections::BTreeSet;
use std::thread;
use std::time::Duration;

use crate::common::{TerminalClient, TmuxServer, Workspace, repo_dir, wait_until};

/// Names that a format or a command line would mangle if the input leaked into either.
const CREATED_NAMES: [&str; 3] = ["plain", "a}b,c", "q\"x$HOME;~"];
const REJECTED_INPUTS: [&str; 2] = ["", "#{GHC_UNSET_FORMAT}"];

#[test]
fn prefix_prompts_take_names_literally() {
    exercise_prompts(
        "prompt-prefix",
        "conf/keymap.tmux.conf",
        &["C-a", "N"],
        &["C-a", "?"],
    );
}

#[test]
fn meta_prompts_take_names_literally() {
    exercise_prompts(
        "prompt-meta",
        "conf/keymap.nix.tmux.conf",
        &["M-N"],
        &["M-?"],
    );
}

fn exercise_prompts(name: &str, keymap: &str, new_key: &[&str], rename_key: &[&str]) {
    let workspace = Workspace::new(name);
    let server = TmuxServer::new(&workspace, "tmux");
    server.run("new-session -d -s main -x 120 -y 30".split_whitespace());
    server.run(["set-option", "-g", "status-keys", "emacs"]);
    server.run(["set-option", "-g", "detach-on-destroy", "off"]);
    server.run([
        "source-file",
        repo_dir().join(keymap).to_str().expect("keymap"),
    ]);
    let client = TerminalClient::attach(&server, &workspace, "main", 120, 30);

    let sessions = || -> BTreeSet<String> {
        server
            .run(["list-sessions", "-F", "#{session_name}"])
            .lines()
            .map(str::to_string)
            .collect()
    };
    let back_to_main = || server.run(["switch-client", "-c", client.name(), "-t", "main"]);
    let submit = |key: &[&str], input: &str| {
        back_to_main();
        client.press(key);
        // No format exposes an open prompt; give the binding time to open it.
        thread::sleep(Duration::from_millis(300));
        client.press(&["C-u"]);
        if !input.is_empty() {
            client.type_text(input);
        }
        client.press(&["Enter"]);
        thread::sleep(Duration::from_millis(100));
    };

    for created in CREATED_NAMES {
        submit(new_key, created);
        wait_until(&format!("{keymap}: session {created:?}"), || {
            sessions().contains(created)
        });
        back_to_main();
        server.run(["kill-session", "-t", &format!("={created}")]);
    }

    for (index, input) in REJECTED_INPUTS.into_iter().enumerate() {
        let before = sessions();
        submit(new_key, input);
        // A later submission through the same client proves the rejected one ran.
        let sentinel = format!("sentinel-{index}");
        submit(new_key, &sentinel);
        wait_until(&format!("{keymap}: session {sentinel}"), || {
            sessions().contains(&sentinel)
        });
        let mut expected = before;
        expected.insert(sentinel.clone());
        assert_eq!(
            sessions(),
            expected,
            "{keymap}: input {input:?} created a session"
        );
        back_to_main();
        server.run(["kill-session", "-t", &format!("={sentinel}")]);
    }

    submit(rename_key, "");
    submit(rename_key, "renamed");
    wait_until(&format!("{keymap}: the renamed session"), || {
        sessions().contains("renamed")
    });
    assert_eq!(
        sessions(),
        BTreeSet::from(["renamed".to_string()]),
        "{keymap}"
    );
    assert_eq!(
        server.run(["show-options", "-sqv", "@GHC_SESSION_NAME_INPUT"]),
        "",
        "{keymap}: the prompt input outlived its command"
    );
}
