use std::ffi::OsStr;
use std::fs;
use std::os::unix::fs::{PermissionsExt, symlink};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::Once;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

use super::process::process_exists;

/// The repository root, which holds the tmux config, scripts and themes under test.
pub fn repo_dir() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../..")
        .canonicalize()
        .expect("repository root")
}

/// The renderer binary that Cargo builds for integration tests.
pub fn renderer_binary() -> &'static Path {
    Path::new(env!("CARGO_BIN_EXE_ghc-tmux-status"))
}

/// The first executable `program` on PATH, resolved before a test shadows it with a stand-in.
pub fn which(program: &str) -> PathBuf {
    let path = std::env::var_os("PATH").expect("PATH");
    std::env::split_paths(&path)
        .map(|dir| dir.join(program))
        .find(|candidate| {
            candidate
                .metadata()
                .is_ok_and(|meta| meta.is_file() && meta.permissions().mode() & 0o111 != 0)
        })
        .unwrap_or_else(|| panic!("{program} on PATH"))
}

/// The real tmux, which recording and faulting stand-ins forward to.
pub fn real_tmux() -> PathBuf {
    which("tmux")
}

/**
 * A command that runs outside any tmux: the caller's TMUX and TMUX_PANE would let
 * tmux clients and the renderer reach the developer's own server.
 */
pub fn outside_tmux(program: impl AsRef<OsStr>) -> Command {
    let mut command = Command::new(program);
    command.env_remove("TMUX").env_remove("TMUX_PANE");
    command
}

/// PATH with `dir` searched first, so its fixtures shadow real programs.
pub fn path_with(dir: &Path) -> String {
    match std::env::var("PATH") {
        Ok(path) => format!("{}:{path}", dir.display()),
        Err(_) => dir.display().to_string(),
    }
}

/// Command output as text without the trailing newline; inner spaces are significant.
pub fn text(bytes: &[u8]) -> String {
    String::from_utf8_lossy(bytes)
        .trim_end_matches('\n')
        .to_string()
}

/// A file's text without its trailing newline; a file not written yet reads as empty.
pub fn read_text(path: &Path) -> String {
    fs::read(path).map(|bytes| text(&bytes)).unwrap_or_default()
}

/// Writes an executable file, creating its parent directories.
pub fn write_executable(path: &Path, content: &str) {
    fs::create_dir_all(path.parent().expect("executable parent")).expect("create parent");
    fs::write(path, content).expect("write executable");
    fs::set_permissions(path, fs::Permissions::from_mode(0o755)).expect("chmod executable");
}

/**
 * A scratch directory removed on drop.
 *
 * It lives directly under /tmp: the per-user TMPDIR on macOS is long enough to push
 * tmux socket paths past the 104-byte `sun_path` limit.
 *
 * Servers keep their sockets here, and a server whose socket is gone can no longer
 * be told to exit. Dropping the workspace therefore kills every server listening in
 * it first, whatever order its owners are dropped in.
 *
 * An interrupted run skips every drop, so the first workspace of a test process
 * also reclaims workspaces whose creating process is gone.
 */
pub struct Workspace {
    path: PathBuf,
}

impl Workspace {
    pub fn new(name: &str) -> Self {
        static RECLAIM: Once = Once::new();
        static NEXT: AtomicUsize = AtomicUsize::new(0);
        RECLAIM.call_once(reclaim_abandoned_workspaces);
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map_or(0, |elapsed| elapsed.subsec_nanos());
        let path = PathBuf::from(WORKSPACE_ROOT).join(format!(
            "{WORKSPACE_PREFIX}{name}-{}-{}-{nanos}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir(&path).expect("create workspace");
        Self { path }
    }

    pub fn path(&self) -> &Path {
        &self.path
    }

    pub fn join(&self, relative: impl AsRef<Path>) -> PathBuf {
        self.path.join(relative)
    }
}

impl Drop for Workspace {
    fn drop(&mut self) {
        kill_servers(&self.path);
        let _ = fs::remove_dir_all(&self.path);
    }
}

const WORKSPACE_ROOT: &str = "/tmp";
const WORKSPACE_PREFIX: &str = "ghc-tmux-";

/// Kills every tmux server whose socket lives directly in `dir`.
fn kill_servers(dir: &Path) {
    let sockets = fs::read_dir(dir)
        .into_iter()
        .flatten()
        .flatten()
        .map(|entry| entry.path())
        .filter(|path| {
            path.extension()
                .is_some_and(|extension| extension == "sock")
        });
    for socket in sockets {
        let _ = outside_tmux("tmux")
            .arg("-S")
            .arg(&socket)
            .arg("kill-server")
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status();
    }
}

/**
 * Removes the workspaces, and their servers, of test processes that no longer
 * exist. A live process keeps its workspaces, including one that reused a dead
 * test's pid: reclaiming is best effort and never touches a workspace in use.
 */
fn reclaim_abandoned_workspaces() {
    let Ok(entries) = fs::read_dir(WORKSPACE_ROOT) else {
        return;
    };
    for path in entries.flatten().map(|entry| entry.path()) {
        let Some(pid) = workspace_pid(&path) else {
            continue;
        };
        if pid != std::process::id() && !process_exists(pid) {
            kill_servers(&path);
            let _ = fs::remove_dir_all(&path);
        }
    }
}

/// The creating process of a `ghc-tmux-<name>-<pid>-<sequence>-<nanos>` workspace.
fn workspace_pid(path: &Path) -> Option<u32> {
    let name = path.file_name()?.to_str()?.strip_prefix(WORKSPACE_PREFIX)?;
    let mut fields = name.rsplitn(4, '-');
    let (_nanos, _sequence, pid, _name) = (
        fields.next()?,
        fields.next()?,
        fields.next()?,
        fields.next()?,
    );
    pid.parse().ok()
}

/**
 * A HOME laid out like a deployed config: the renderer under
 * `.config/tmux/bin` and scripts under `.config/tmux/script`, where tmux.conf,
 * the loader and the status scheduler look for them.
 */
pub struct TmuxHome {
    path: PathBuf,
}

impl TmuxHome {
    pub fn new(workspace: &Workspace, name: &str) -> Self {
        let path = workspace.join(name);
        fs::create_dir_all(path.join(".config/tmux/bin")).expect("create home bin");
        fs::create_dir_all(path.join(".config/tmux/script")).expect("create home script");
        Self { path }
    }

    pub fn path(&self) -> &Path {
        &self.path
    }

    pub fn renderer_path(&self) -> PathBuf {
        self.path.join(".config/tmux/bin/ghc-tmux-status")
    }

    pub fn script_path(&self, name: &str) -> PathBuf {
        self.path.join(".config/tmux/script").join(name)
    }

    /// Deploys the freshly built renderer, as script/build.mjs would.
    pub fn link_renderer(&self) {
        symlink(renderer_binary(), self.renderer_path()).expect("link renderer");
    }

    /// Deploys a copy of a repository script, keeping its executable bit.
    pub fn install_script(&self, name: &str) {
        fs::copy(repo_dir().join("script").join(name), self.script_path(name))
            .expect("install script");
    }
}
