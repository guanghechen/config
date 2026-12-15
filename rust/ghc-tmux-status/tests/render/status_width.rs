/*!
 * Status02 width budgets. The session list drops metrics as its client narrows,
 * and sampled session states add prefixes the list must budget for without a new
 * render: a state change only redraws through tmux formats, so it must neither
 * rewrite a cache nor publish a render revision.
 */

use std::collections::{BTreeMap, BTreeSet};

use crate::common::ControlClient;
use crate::fixture::RenderFixture;
use crate::formats::{normalized, session_range_ids, width_thresholds};

const LEFT: &str = "@GHC_SL_STATUS02_LEFT";
const SESSION_FORMAT: &str = "@GHC_SL_STATUS02_SESSION_FORMAT";
/// The session caches a guarded apply publishes, in snapshot order.
const CACHE_OPTIONS: [&str; 5] = [
    LEFT,
    "@GHC_SL_STATUS02_RIGHT",
    SESSION_FORMAT,
    "@GHC_SL_STATUS02_CURRENT_FORMAT",
    "@GHC_SL_RENDER_KEY",
];

#[test]
fn a_short_session_list_budgets_state_prefixes() {
    verify_width_budget(
        "width-short",
        &["alpha", "beta", "gamma", "delta"].map(String::from),
    );
}

#[test]
fn a_bounded_session_list_budgets_state_prefixes() {
    let names: Vec<String> = (0..40).map(|index| format!("s{index:02}")).collect();
    verify_width_budget("width-bounded", &names);
}

/// Checks both row layouts; the second re-renders over the first's caches.
fn verify_width_budget(fixture_name: &str, names: &[String]) {
    let fixture = WidthFixture::new(fixture_name, names);
    for rows in ["2", "1"] {
        verify_rows(&fixture, rows);
    }
}

fn verify_rows(fixture: &WidthFixture, rows: &str) {
    let server = &fixture.render.server;
    server.run(["set-option", "-g", "@GHC_SL_ROWS", rows]);
    fixture.sample(&[], &[], &[]);
    fixture.render.apply();
    let snapshot = fixture.cached();
    assert!(
        snapshot.iter().all(|cache| !cache.is_empty()),
        "rows={rows}: the guarded apply did not publish every cache"
    );
    // tmux time-expands these formats into an 8 KiB buffer and drops longer ones.
    for cache in &snapshot[1..3] {
        assert!(
            cache.len() < 8192,
            "rows={rows}: a time-expanded cache is {} bytes",
            cache.len()
        );
    }
    fixture.render.apply();
    assert_eq!(
        fixture.cached(),
        snapshot,
        "rows={rows}: a settled apply changed the rendered cache"
    );

    let visible = session_range_ids(&snapshot[0]);
    assert!(
        visible.contains(&fixture.owner),
        "rows={rows}: the owner is missing from the visible list {visible:?}"
    );
    let hidden: Vec<String> = fixture
        .ids
        .iter()
        .filter(|id| !visible.contains(id))
        .cloned()
        .collect::<BTreeSet<_>>()
        .into_iter()
        .collect();
    if fixture.ids.len() == 40 {
        assert!(
            !hidden.is_empty(),
            "the large fixture must exercise the bounded session list"
        );
    }
    let thresholds = width_thresholds(&snapshot[2]);
    assert!(
        !thresholds.is_empty(),
        "rows={rows}: the session format has no width thresholds"
    );
    let scenarios = scenarios(&visible, &hidden);

    // Probe every threshold, shifted by each state's extra width, and one column around it.
    let mut widths = BTreeSet::from([1, 800]);
    for scenario in &scenarios {
        let extra = extra_width(scenario, &visible);
        for threshold in &thresholds {
            for offset in [0, extra] {
                for delta in [-1, 0, 1] {
                    widths.insert((threshold + offset + delta).max(1));
                }
            }
        }
    }
    let mut lookup_widths = widths.clone();
    for scenario in &scenarios {
        let extra = extra_width(scenario, &visible);
        lookup_widths.extend(widths.iter().map(|width| (width - extra).max(1)));
    }
    let mut baseline = BTreeMap::new();
    for &width in &lookup_widths {
        fixture.resize(width);
        baseline.insert(width, fixture.session_list());
    }
    fixture.resize(1);
    let minimum_right = fixture.rendered_width(SESSION_FORMAT);
    let wide_baseline = normalized(&fixture.expand(&fixture.wide, SESSION_FORMAT));
    if snapshot[2].contains("@GHC_SYM_CPU") {
        assert!(
            wide_baseline.contains("100%"),
            "rows={rows}: metric percent escaping changed"
        );
    }
    let revision = fixture.render_revision();
    assert!(
        !revision.is_empty(),
        "rows={rows}: the guarded apply did not publish a server render revision"
    );

    for scenario in &scenarios {
        let label = scenario.label;
        fixture.sample(&scenario.running, &scenario.bell, &scenario.waiting);
        server.run([
            "set-option",
            "-s",
            "@GHC_SL_SCHED_ACTIVE",
            if scenario.active { "1" } else { "0" },
        ]);
        let extra = extra_width(scenario, &visible);
        for &width in &widths {
            fixture.resize(width);
            assert_eq!(
                fixture.session_list(),
                baseline[&(width - extra).max(1)],
                "rows={rows} state={label} width={width} extra={extra}: \
                 metrics did not follow the visible extra-prefix budget"
            );
            if rows == "2" {
                let left_width = fixture.rendered_width(LEFT);
                let right_width = fixture.rendered_width(SESSION_FORMAT);
                if width >= left_width + minimum_right {
                    assert!(
                        left_width + right_width <= width,
                        "state={label}: the row needs {} columns, has {width}",
                        left_width + right_width
                    );
                }
            }
            assert_eq!(
                normalized(&fixture.expand(&fixture.wide, SESSION_FORMAT)),
                wide_baseline,
                "rows={rows} state={label} width={width}: the wide client's list changed"
            );
        }
        assert_eq!(
            fixture.cached(),
            snapshot,
            "rows={rows} state={label}: a state transition rewrote a rendered cache"
        );
        assert_eq!(
            fixture.render_revision(),
            revision,
            "rows={rows} state={label}: a state transition published a render revision"
        );
    }
    server.run(["set-option", "-s", "@GHC_SL_SCHED_ACTIVE", "1"]);
    fixture.sample(&[], &[], &[]);
    fixture.resize(800);
}

/// Sampled states for the visible and hidden sessions; inactive scheduling ignores samples.
struct Scenario {
    label: &'static str,
    waiting: Vec<String>,
    running: Vec<String>,
    bell: Vec<String>,
    active: bool,
}

fn scenarios(visible: &[String], hidden: &[String]) -> Vec<Scenario> {
    let every = |step: usize| -> Vec<String> { visible.iter().step_by(step).cloned().collect() };
    let scenario = |label, waiting: Vec<String>, running, bell, active| Scenario {
        label,
        waiting,
        running,
        bell,
        active,
    };
    let all = visible.to_vec();
    vec![
        scenario("running", vec![], all.clone(), vec![], true),
        scenario("bell", vec![], vec![], all.clone(), true),
        scenario("both", vec![], all.clone(), all.clone(), true),
        scenario("mixed", vec![], every(2), every(3), true),
        scenario("waiting", all.clone(), vec![], all.clone(), true),
        scenario("all", all.clone(), all.clone(), all.clone(), true),
        scenario("overlap", every(2), every(3), every(4), true),
        scenario("hidden", vec![], hidden.to_vec(), hidden.to_vec(), true),
        scenario("inactive", vec![], all.clone(), all, false),
    ]
}

/// Each sampled state beyond a visible session's first adds one two-column prefix.
fn extra_width(scenario: &Scenario, visible: &[String]) -> i64 {
    if !scenario.active {
        return 0;
    }
    visible
        .iter()
        .map(|item| {
            let states = [&scenario.waiting, &scenario.running, &scenario.bell]
                .iter()
                .filter(|group| group.contains(item))
                .count() as i64;
            2 * (states - 1).max(0)
        })
        .sum()
}

/// Like the sampler: memberships, plus `|2$id|` or `|3$id|` for two or three states.
fn session_states(waiting: &[String], running: &[String], bell: &[String]) -> String {
    let groups = [('W', waiting), ('R', running), ('B', bell)];
    let items: BTreeSet<&String> = groups.iter().flat_map(|(_, group)| group.iter()).collect();
    let mut value = String::from("sample:");
    for item in items {
        let kinds: Vec<char> = groups
            .iter()
            .filter(|(_, group)| group.contains(item))
            .map(|(kind, _)| *kind)
            .collect();
        for kind in &kinds {
            value.push_str(&format!("|{kind}{item}|"));
        }
        if kinds.len() >= 2 {
            value.push_str(&format!("|{}{item}|", kinds.len()));
        }
    }
    value
}

/**
 * Sessions of 800 columns, metrics at their widest, and two control clients on the
 * first session: `narrow` walks the probe widths while `wide` stays at 800.
 */
struct WidthFixture {
    // Declared before the render fixture: clients go before their server.
    narrow: ControlClient,
    wide: ControlClient,
    render: RenderFixture,
    owner: String,
    ids: Vec<String>,
}

impl WidthFixture {
    fn new(fixture_name: &str, names: &[String]) -> Self {
        let render = RenderFixture::new(fixture_name);
        let ids: Vec<String> = names
            .iter()
            .map(|name| render.new_session(name, Some((800, 40)), &["/bin/sleep", "420"]))
            .collect();
        let owner = ids[0].clone();
        render.load_status02();
        for (option, value) in [
            ("@GHC_CPU_NOW", "100"),
            ("@GHC_MEM_NOW", "100"),
            ("@GHC_NET_NOW", "↓99.9G ↑99.9G"),
        ] {
            render.server.run(["set-option", "-g", option, value]);
        }
        let narrow = ControlClient::attach(&render.server, &owner);
        let wide = ControlClient::attach(&render.server, &owner);
        for client in [&narrow, &wide] {
            render
                .server
                .run(["refresh-client", "-t", client.name(), "-C", "800,40"]);
        }
        Self {
            narrow,
            wide,
            render,
            owner,
            ids,
        }
    }

    /// Expands an option's format for `client` against the owner session.
    fn expand(&self, client: &ControlClient, option: &str) -> String {
        self.render
            .expand(client.name(), &self.owner, &format!("#{{E:{option}}}"))
    }

    /// The narrow client's session list, with its clock and session ages normalized.
    fn session_list(&self) -> String {
        normalized(&self.expand(&self.narrow, SESSION_FORMAT))
    }

    /// The display width of an option's format for the narrow client.
    fn rendered_width(&self, option: &str) -> i64 {
        let width = self.render.expand(
            self.narrow.name(),
            &self.owner,
            &format!("#{{w:#{{E:{option}}}}}"),
        );
        width.parse().expect("rendered width")
    }

    fn resize(&self, width: i64) {
        self.render.server.run([
            "refresh-client",
            "-t",
            self.narrow.name(),
            "-C",
            &format!("{width},40"),
        ]);
    }

    fn cached(&self) -> Vec<String> {
        CACHE_OPTIONS
            .iter()
            .map(|option| {
                self.render
                    .server
                    .run(["show-options", "-qv", "-t", &self.owner, option])
            })
            .collect()
    }

    fn render_revision(&self) -> String {
        self.render
            .server
            .run(["show-options", "-sqv", "@GHC_SL_RENDER_REV"])
    }

    fn sample(&self, running: &[String], bell: &[String], waiting: &[String]) {
        self.render.server.run([
            "set-option",
            "-s",
            "@GHC_SL_SESSION_STATES",
            &session_states(waiting, running, bell),
        ]);
    }
}
