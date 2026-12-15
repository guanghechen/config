/*!
 * The renderer's `session swap` moves the current session in the session order
 * under a server-revision CAS. A tmux proxy (fixtures/swap-tmux-proxy.sh) forces
 * conflicts, delays and replacements around the CAS to reach each outcome.
 */

use std::fs;
use std::path::PathBuf;
use std::process::{Command, Output};

use crate::common::{
    BoundedCommand, TmuxServer, Workspace, bounded_wait, outside_tmux, path_with, read_text,
    real_tmux, renderer_binary, text, write_executable,
};
use crate::support::assert_silent_success;

const TMUX_PROXY: &str = include_str!("fixtures/swap-tmux-proxy.sh");
const ORDER: &str = "@GHC_SL_SESSION_ORDER";
const REVISION: &str = "@GHC_SL_SESSION_ORDER_REV";
const OPERATION: &str = "@GHC_SL_SESSION_ORDER_OP";
const NAVIGATION_READ: &str = "__GHC_STATUS_NAVIGATION__";

/// Sessions alpha, beta and gamma, with gamma current, and the proxy on PATH.
struct SwapFixture {
    workspace: Workspace,
    server: TmuxServer,
    tmux_env: String,
    bin: PathBuf,
    alpha: String,
    beta: String,
    gamma: String,
}

impl SwapFixture {
    fn new(name: &str) -> Self {
        let workspace = Workspace::new(name);
        let server = TmuxServer::new(&workspace, "tmux");
        let pane = server.run("new-session -dP -F #{pane_id} -s alpha".split_whitespace());
        server.run(["new-session", "-d", "-s", "beta"]);
        server.run(["new-session", "-d", "-s", "gamma"]);
        let session_id = |session: &str| server.format(&format!("{session}:0.0"), "#{session_id}");
        let (alpha, beta, gamma) = (session_id("alpha"), session_id("beta"), session_id("gamma"));
        server.run(["set", "-g", "@GHC_SL_MODE", "02"]);
        server.run(["set", "-s", "@GHC_SL_SCHED_ACTIVE", "0"]);
        server.run(["set", "-s", "@GHC_SL_SCHED_GEN", "1"]);
        let tmux_env = server.tmux_env(&pane);

        // Without TMUX_PANE the renderer acts on tmux's default session, the newest.
        let current = outside_tmux("tmux")
            .args(["display-message", "-p", "#{session_name}"])
            .env("TMUX", &tmux_env)
            .bounded_output();
        assert_eq!(
            text(&current.stdout),
            "gamma",
            "the isolated swap context drifted"
        );

        let bin = workspace.join("bin");
        write_executable(&bin.join("tmux"), TMUX_PROXY);
        Self {
            workspace,
            server,
            tmux_env,
            bin,
            alpha,
            beta,
            gamma,
        }
    }

    fn initial_order(&self) -> String {
        [&self.alpha, &self.beta, &self.gamma]
            .map(String::as_str)
            .join("\t")
    }

    fn one_gamma_move(&self) -> String {
        [&self.gamma, &self.beta, &self.alpha]
            .map(String::as_str)
            .join("\t")
    }

    fn two_gamma_moves(&self) -> String {
        [&self.beta, &self.gamma, &self.alpha]
            .map(String::as_str)
            .join("\t")
    }

    /// `session swap next` through the proxy; `env` drives the proxy's faults.
    fn swap_command(&self, env: &[(&str, &str)]) -> Command {
        let mut command = outside_tmux(renderer_binary());
        command
            .args(["session", "swap", "next"])
            .env("TMUX", &self.tmux_env)
            .env("PATH", path_with(&self.bin))
            .env("GHC_SWAP_REAL_TMUX", real_tmux())
            .env("GHC_SWAP_TMUX_CALLS", self.workspace.join("tmux-calls"))
            .envs(env.iter().copied());
        command
    }

    fn swap(&self, env: &[(&str, &str)]) -> Output {
        self.swap_command(env).bounded_output()
    }

    fn set_order(&self, order: &str) {
        self.server.run(["set", "-g", ORDER, order]);
    }

    fn set_server_option(&self, option: &str, value: &str) {
        self.server.run(["set", "-s", option, value]);
    }

    fn order(&self) -> String {
        self.server.run(["show", "-gqv", ORDER])
    }

    fn server_option(&self, name: &str) -> String {
        self.server.run(["show", "-sqv", name])
    }

    fn tmux_calls(&self) -> String {
        read_text(&self.workspace.join("tmux-calls"))
    }

    fn navigation_reads(&self) -> usize {
        self.tmux_calls()
            .lines()
            .filter(|line| line.contains(NAVIGATION_READ))
            .count()
    }

    fn marker(&self, name: &str) -> String {
        self.workspace.join(name).display().to_string()
    }
}

#[test]
fn swap_without_a_recorded_order_starts_from_creation_order() {
    let swap = SwapFixture::new("swap-unset");
    let output = swap.swap(&[]);
    assert!(output.status.success(), "swap from an unset order failed");
    assert_eq!(swap.order(), swap.one_gamma_move());
}

#[test]
fn a_session_local_order_cannot_shadow_the_server_revision() {
    let swap = SwapFixture::new("swap-local-override");
    let initial = swap.initial_order();
    swap.set_order(&initial);
    swap.set_server_option(REVISION, "10");
    swap.server.run(["set", "-t", "gamma", ORDER, &initial]);
    swap.server.run(["set", "-t", "gamma", REVISION, "shadow"]);
    assert_silent_success(&swap.swap(&[]), "swap under a local override");
    assert_eq!(
        swap.order(),
        swap.one_gamma_move(),
        "the local order shadowed the server revision CAS"
    );
}

#[test]
fn a_cas_applied_before_a_client_timeout_stays_committed() {
    let swap = SwapFixture::new("swap-applied-timeout");
    swap.set_order(&swap.initial_order());
    swap.set_server_option(REVISION, "15");
    swap.server.run(["set", "-su", OPERATION]);
    swap.set_server_option("@GHC_SL_SCHED_ACTIVE", "0");
    let marker = swap.marker("cas-delay-applied");
    let output = swap.swap(&[
        ("GHC_SWAP_REVISION_OPTION", REVISION),
        ("GHC_SWAP_OPERATION_OPTION", OPERATION),
        ("GHC_SWAP_DELAY_AFTER_CAS", "1"),
        ("GHC_SWAP_DELAY_MARKER", &marker),
    ]);
    assert_silent_success(&output, "a timed-out applied CAS");
    assert_eq!(
        swap.order(),
        swap.one_gamma_move(),
        "the committed order was lost"
    );
    assert_eq!(
        swap.server_option(REVISION),
        "16",
        "the committed revision was lost"
    );
    assert_ne!(
        swap.server_option(OPERATION),
        "",
        "the operation token was lost"
    );
}

#[test]
fn an_unknown_cas_outcome_keeps_a_replacement_order() {
    let swap = SwapFixture::new("swap-unknown-outcome");
    let initial = swap.initial_order();
    swap.set_order(&initial);
    swap.set_server_option(REVISION, "17");
    swap.set_server_option(OPERATION, "previous");
    swap.set_server_option("@GHC_SL_SCHED_ACTIVE", "0");
    let marker = swap.marker("cas-delay-unknown");
    let output = swap.swap(&[
        ("GHC_SWAP_REVISION_OPTION", REVISION),
        ("GHC_SWAP_OPERATION_OPTION", OPERATION),
        ("GHC_SWAP_DELAY_AFTER_CAS", "1"),
        ("GHC_SWAP_DELAY_MARKER", &marker),
        ("GHC_SWAP_REPLACE_AFTER_CAS", "1"),
        ("GHC_SWAP_REPLACEMENT_ORDER", &initial),
    ]);
    assert_silent_success(&output, "an unknown CAS outcome");
    assert_eq!(
        swap.order(),
        initial,
        "the replacement order was overwritten"
    );
    assert!(
        swap.tmux_calls()
            .contains("display-message Session swap outcome unknown; inspect session order"),
        "the unknown outcome was not reported"
    );
}

#[test]
fn a_render_failure_keeps_the_committed_order() {
    let swap = SwapFixture::new("swap-render-failure");
    swap.set_order(&swap.initial_order());
    swap.set_server_option(REVISION, "20");
    swap.set_server_option("@GHC_SL_SCHED_ACTIVE", "1");
    swap.set_server_option("@GHC_SL_SCHED_GEN", "invalid");
    assert_silent_success(&swap.swap(&[]), "a swap whose render fails");
    assert_eq!(
        swap.order(),
        swap.one_gamma_move(),
        "the render failure lost the order"
    );
    assert!(
        swap.tmux_calls()
            .contains("display-message Session order updated; status refresh pending"),
        "the pending refresh was not reported"
    );
}

#[test]
fn concurrent_swaps_retry_until_both_apply() {
    let swap = SwapFixture::new("swap-concurrent");
    swap.set_server_option("@GHC_SL_SCHED_ACTIVE", "0");
    swap.set_server_option("@GHC_SL_SCHED_GEN", "1");
    swap.set_server_option(REVISION, "30");
    swap.set_order(&swap.initial_order());
    // The proxy holds each worker after its first navigation read until both have read.
    let barrier = swap.workspace.join("barrier");
    fs::create_dir(&barrier).expect("create barrier");
    let barrier = barrier.display().to_string();
    let workers = ["one", "two"].map(|worker| {
        swap.swap_command(&[
            ("GHC_SWAP_REVISION_OPTION", REVISION),
            ("GHC_SWAP_BARRIER_DIR", &barrier),
            ("GHC_SWAP_WORKER_ID", worker),
        ])
        .spawn()
        .expect("spawn swap")
    });
    for mut worker in workers {
        let status = bounded_wait(&mut worker, "a concurrent swap");
        assert!(status.success(), "a concurrent swap failed: {status:?}");
    }
    assert_eq!(
        swap.order(),
        swap.two_gamma_moves(),
        "a concurrent swap was lost"
    );
    assert!(
        swap.navigation_reads() >= 3,
        "the conflicting CAS did not retry: {} reads",
        swap.navigation_reads()
    );
}

#[test]
fn exhausted_retries_leave_the_order_unchanged() {
    let swap = SwapFixture::new("swap-retry-exhaustion");
    let initial = swap.initial_order();
    swap.set_order(&initial);
    swap.set_server_option(REVISION, "40");
    let output = swap.swap(&[
        ("GHC_SWAP_REVISION_OPTION", REVISION),
        ("GHC_SWAP_FORCE_CONFLICT", "1"),
    ]);
    assert_silent_success(&output, "a swap that exhausts its retries");
    assert_eq!(swap.order(), initial, "retry exhaustion mutated the order");
    assert_eq!(
        swap.navigation_reads(),
        3,
        "retry exhaustion read a different number of times"
    );
    assert!(
        swap.tmux_calls()
            .contains("display-message Session order changed concurrently; retry"),
        "retry exhaustion was not reported"
    );
}
