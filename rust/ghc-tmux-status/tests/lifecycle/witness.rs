/*!
 * The renderer snapshot carries per-session cache witnesses in fields 10–13. An
 * invalid cache yields missing witnesses before Rust repairs it; the next
 * snapshot carries the repaired render key. The snapshot is inspected as tmux
 * emits it for Rust, before the repair. A column limit alone retains these
 * zero-width payloads and fails the assertion.
 */

use std::fs;

use crate::common::{BoundedCommand, assert_success};
use crate::support::{REFRESH_PROXY, ScriptedTmux, loaded_lifecycle_with_clients};

const CACHE_OPTIONS: [&str; 4] = [
    "@GHC_SL_STATUS02_LEFT",
    "@GHC_SL_STATUS02_RIGHT",
    "@GHC_SL_STATUS02_SESSION_FORMAT",
    "@GHC_SL_STATUS02_CURRENT_FORMAT",
];

#[derive(Clone, Copy, Debug)]
enum Witness {
    Missing,
    Valid,
}

/// Whether every snapshot row of `session_id` carries `expectation` in fields 10–13.
fn witnesses_hold(snapshot: &str, session_id: &str, expectation: Witness) -> bool {
    let rows = snapshot
        .lines()
        .skip_while(|line| *line != "__GHC_STATUS_SESSIONS__")
        .skip(1)
        .take_while(|line| *line != "__GHC_STATUS_CLIENTS__");
    let mut found = false;
    for row in rows {
        let fields: Vec<&str> = row.split('\t').collect();
        if fields[0] != session_id {
            continue;
        }
        found = true;
        let expected = match expectation {
            Witness::Missing => String::new(),
            Witness::Valid => {
                // The render key without its leading `<mode>:<layout>:` prefix.
                let key = fields.get(8).copied().unwrap_or_default();
                let key = match key.splitn(3, ':').collect::<Vec<_>>()[..] {
                    [_, _, rest] => rest,
                    _ => key,
                };
                format!("#{{?0,{key},}}")
            }
        };
        let field = |index: usize| fields.get(index).copied().unwrap_or_default();
        if (9..=12).any(|index| field(index) != expected) {
            return false;
        }
    }
    found
}

fn assert_cache_witnesses(case: &str, cache_value: &str) {
    let (lifecycle, _home, _clients) = loaded_lifecycle_with_clients(&format!("witness-{case}"), 2);
    let proxy = ScriptedTmux::install(&lifecycle.workspace, "refresh", REFRESH_PROXY);
    lifecycle.active_status02(49);
    let session_id = lifecycle.state("#{session_id}");
    for option in CACHE_OPTIONS {
        lifecycle
            .server
            .run(["set", "-t", &lifecycle.pane, option, cache_value]);
    }

    let snapshot_path = proxy.file("witness-snapshot");
    for expectation in [Witness::Missing, Witness::Valid] {
        let mut render = lifecycle.renderer();
        proxy
            .route(&mut render)
            .args(["apply", "client-resized"])
            .env("TMUX_PANE", &lifecycle.pane)
            .env("GHC_TMUX_SNAPSHOT_OUTPUT", &snapshot_path);
        let output = render.bounded_output();
        assert_success(&output, "the render");
        let snapshot =
            String::from_utf8_lossy(&fs::read(&snapshot_path).expect("read snapshot")).into_owned();
        assert!(
            witnesses_hold(&snapshot, &session_id, expectation),
            "{case} cache did not produce {expectation:?} snapshot witnesses"
        );
    }
}

fn combining_marks() -> String {
    "\u{301}".repeat(4096)
}

#[test]
fn an_oversized_style_cache_is_witnessed_missing_then_repaired() {
    assert_cache_witnesses("style", &"#[default]".repeat(1000));
}

#[test]
fn a_zero_width_combining_cache_is_witnessed_missing_then_repaired() {
    assert_cache_witnesses("combining", &combining_marks());
}

#[test]
fn a_forged_witness_cache_is_witnessed_missing_then_repaired() {
    assert_cache_witnesses("forged", &format!("#{{?0,{},}}", combining_marks()));
}
