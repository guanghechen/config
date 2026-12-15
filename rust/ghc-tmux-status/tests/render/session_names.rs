/*!
 * Session names reach status02 formats that tmux both format-expands and
 * time-expands. Each name must render literally in its session-list item, keep the
 * item's styles through state prefixes, and stay navigable, an empty name included.
 */

use crate::common::{BoundedCommand, ControlClient, assert_success, text};
use crate::fixture::RenderFixture;
use crate::formats::has_clock;

const SLEEP: [&str; 2] = ["/bin/sleep", "120"];

#[test]
fn strftime_hours_render_literally() {
    assert_name_renders_literally("names-hour", "literal-%H");
}

#[test]
fn strftime_years_render_literally() {
    assert_name_renders_literally("names-year", "year-%Y");
}

#[test]
fn a_trailing_percent_renders_literally() {
    assert_name_renders_literally("names-percent", "rate-100%");
}

#[test]
fn an_escaped_percent_renders_literally() {
    assert_name_renders_literally("names-escaped", "repeat-%%H");
}

#[test]
fn strftime_whitespace_renders_literally() {
    assert_name_renders_literally("names-space", "line-%n%t");
}

#[test]
fn format_and_style_characters_render_literally() {
    assert_name_renders_literally("names-format", "mix-%H#[],}中");
}

#[test]
fn an_unnamed_session_renders_and_navigates() {
    let fixture = NamesFixture::new("names-unnamed");
    // tmux accepts an empty name; status02 must still render and navigate it.
    let unnamed = fixture.render.new_session("", None, &SLEEP);
    let title = format!("\u{f07e2} {unnamed}");
    let pane = fixture.render.server.format(&unnamed, "#{pane_id}");
    for rows in ["1", "2"] {
        fixture.set_rows(rows);
        fixture.switch_to(&unnamed);
        fixture.render.apply();
        assert_eq!(fixture.status(&unnamed), status_for(rows), "rows={rows}");
        fixture.session_item(&unnamed, &unnamed, &title);

        let state = fixture
            .render
            .renderer(&["dump-state"])
            .env("TMUX_PANE", &pane)
            .bounded_output();
        assert_success(&state, "dump-state");
        let state = text(&state.stdout);
        let index = state
            .lines()
            .find(|line| line.trim_end().ends_with(&format!(". {unnamed}")))
            .and_then(|line| line.split('.').next())
            .unwrap_or_else(|| panic!("dump-state does not list {unnamed}: {state}"))
            .trim();
        let focus = fixture
            .render
            .renderer(&["session", "focus", index])
            .env("TMUX_PANE", &pane)
            .bounded_output();
        assert_success(&focus, "focusing the unnamed session");

        fixture.switch_to(&fixture.main);
        fixture.render.apply();
        let item = fixture.session_item(&fixture.main, &unnamed, &title);
        // client_last_session is now empty, which must not mark the unnamed item.
        assert!(
            item.contains("#[fg=black,bg=blue,reverse]"),
            "rows={rows}: {item:?}"
        );
    }
}

/**
 * Renders a session named `name` from itself and from `main`, as the current, the
 * last and an ordinary session, with and without sampled state prefixes.
 */
fn assert_name_renders_literally(fixture_name: &str, name: &str) {
    let fixture = NamesFixture::new(fixture_name);
    let target = fixture.render.new_session(name, None, &SLEEP);
    for rows in ["1", "2"] {
        fixture.set_rows(rows);
        fixture.switch_to(&target);
        fixture.render.apply();
        assert_eq!(
            fixture.status(&target),
            status_for(rows),
            "{name:?} rows={rows}"
        );
        fixture.session_item(&target, &target, name);

        // Back on main, the target is the client's last session.
        fixture.switch_to(&fixture.main);
        fixture.render.apply();
        for states in [String::new(), format!("sample|R{target}||B{target}|")] {
            fixture.set_session_states(&states);
            let item = fixture.session_item(&fixture.main, &target, name);
            assert!(
                item.contains("#[fg=black,bg=red,reverse]"),
                "{name:?} rows={rows} states={states:?}: {item:?}"
            );
            if !states.is_empty() {
                assert!(
                    item.contains("#[fg=black,bg=red,nobold]"),
                    "{name:?} rows={rows}: {item:?}"
                );
                assert!(
                    item.contains('⠋') || item.contains('⠴'),
                    "{name:?} rows={rows}: no running frame in {item:?}"
                );
            }
        }
        let right = fixture.expand(&fixture.main, "#{T:status-right}");
        assert!(
            has_clock(&right),
            "{name:?} rows={rows}: no clock in {right:?}"
        );

        // Once another session is the last one, the target is an ordinary item.
        fixture.switch_to(&fixture.other);
        fixture.switch_to(&fixture.main);
        fixture.render.apply();
        let item = fixture.session_item(&fixture.main, &target, name);
        assert!(
            item.contains("#[fg=black,bg=blue,reverse]"),
            "{name:?} rows={rows}: {item:?}"
        );
        assert!(
            item.contains("#[fg=black,bg=blue,nobold]"),
            "{name:?} rows={rows}: {item:?}"
        );
        fixture.set_session_states("");
    }
}

fn status_for(rows: &str) -> &'static str {
    if rows == "1" { "on" } else { "2" }
}

/// Sessions `main` and `other`, status02 with marked item colours, and a 400-column client on main.
struct NamesFixture {
    // Declared before the render fixture: the client goes before its server.
    client: ControlClient,
    render: RenderFixture,
    main: String,
    other: String,
}

impl NamesFixture {
    fn new(name: &str) -> Self {
        let render = RenderFixture::new(name);
        let main = render.new_session("main", Some((400, 40)), &SLEEP);
        let other = render.new_session("other", None, &SLEEP);
        render.load_status02();
        for (option, value) in [
            ("@GHC_SL_FG_SESSION_ITEM_LAST", "red"),
            ("@GHC_SL_FG_SESSION_ITEM_NAME", "blue"),
            ("@GHC_SL_FG_SESSION_ITEM_NUM", "blue"),
            ("@GHC_SL_BG_SESSION_ITEM_NAME", "black"),
            ("@GHC_SL_BG_SESSION_ITEM_NUM", "black"),
        ] {
            render.server.run(["set-option", "-g", option, value]);
        }
        let client = ControlClient::attach(&render.server, &main);
        render
            .server
            .run(["refresh-client", "-t", client.name(), "-C", "400,40"]);
        Self {
            client,
            render,
            main,
            other,
        }
    }

    fn set_rows(&self, rows: &str) {
        self.render
            .server
            .run(["set-option", "-g", "@GHC_SL_ROWS", rows]);
    }

    fn set_session_states(&self, states: &str) {
        self.render
            .server
            .run(["set-option", "-s", "@GHC_SL_SESSION_STATES", states]);
    }

    fn switch_to(&self, session: &str) {
        self.render
            .server
            .run(["switch-client", "-c", self.client.name(), "-t", session]);
    }

    fn status(&self, session: &str) -> String {
        self.render
            .server
            .run(["show-options", "-v", "-t", session, "status"])
    }

    /// Expands `format` for the client against `owner`.
    fn expand(&self, owner: &str, format: &str) -> String {
        self.render.expand(self.client.name(), owner, format)
    }

    /// The session-list item for `target` in `owner`'s first status row, checked to show `name` literally.
    fn session_item(&self, owner: &str, target: &str, name: &str) -> String {
        let row = self.expand(owner, "#{T:status-format[0]}");
        let marker = format!("#[range=session|{target}]");
        let start = row
            .find(&marker)
            .unwrap_or_else(|| panic!("{name:?}: no item for {target} in {row:?}"))
            + marker.len();
        let item = row[start..]
            .split("#[norange]")
            .next()
            .unwrap_or_default()
            .to_string();
        // format_draw folds escaped hashes once more after this expansion.
        assert!(
            item.contains(&name.replace('#', "##")),
            "{name:?} is not literal in {item:?}"
        );
        item
    }
}
