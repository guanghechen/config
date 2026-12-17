/*!
 * The repository's status configuration as the tests load it into a server.
 */

use std::fs;

use super::fixture::repo_dir;
use super::server::TmuxServer;

/**
 * Loads the indicator variables, `theme` (a path under the repository) and the
 * status formats, with status02 selected and its scheduler marked active.
 */
pub fn load_status02(server: &TmuxServer, theme: &str) {
    for config in ["conf/variable.tmux.conf", theme, "theme/general.tmux.conf"] {
        let path = repo_dir().join(config);
        server.run(["source-file", path.to_str().expect("config path")]);
    }
    server.run(["set-option", "-g", "@GHC_SL_MODE", "02"]);
    server.run(["set-option", "-s", "@GHC_SL_SCHED_ACTIVE", "1"]);
}

/// The terminal title format, which tmux.conf sets with `set -g set-titles-string '...'`.
pub fn terminal_title_format() -> String {
    let config = fs::read_to_string(repo_dir().join("tmux.conf")).expect("read tmux.conf");
    config
        .lines()
        .find_map(|line| {
            let mut words = line.split_whitespace();
            let is_setting = words.next() == Some("set")
                && words.next() == Some("-g")
                && words.next() == Some("set-titles-string");
            if !is_setting {
                return None;
            }
            let (_, value) = line.split_once("set-titles-string")?;
            value
                .trim()
                .strip_prefix('\'')?
                .strip_suffix('\'')
                .map(str::to_string)
        })
        .expect("set-titles-string format in tmux.conf")
}
