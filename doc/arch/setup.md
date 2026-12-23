# Platform setup

[Architecture](../arch.md) · [Settings](settings.md) · [Themes](theme.md)

Setup entrypoints prepare runtimes, configure existing application worktrees,
synchronize local settings, and apply the selected theme. They install packages
and modify the machine; they are not validation commands for documentation or
theme changes.

## Entrypoints

| Platform     | Entrypoint                                                       | Distinction                                                      |
| ------------ | ---------------------------------------------------------------- | ---------------------------------------------------------------- |
| Linux / WSL  | [setup/nix/setup.bash](../../setup/nix/setup.bash)               | Requires `sudo` and `apt`; adds Windows Terminal setup under WSL |
| Remote Linux | [setup/nix-remote/setup.bash](../../setup/nix-remote/setup.bash) | Smaller runtime/app set and `nix-remote` edition                 |
| macOS        | [setup/osx/setup.bash](../../setup/osx/setup.bash)               | Reuses Unix helpers with Homebrew and font adjustments           |
| Windows      | [setup/win/setup.ps1](../../setup/win/setup.ps1)                 | Requires PowerShell 7.4+, Git, and winget                        |

## Execution order

1. Check prerequisites, prepare base environment, and clone or fast-forward
   this repository.
2. Bootstrap shell settings and package-manager integration.
3. Prepare the selected runtimes; refresh the shell environment when needed.
4. Run platform config and app installers, then apply the theme. Print the
   collected result of optional steps.

Every run asks Cargo to install or update `kit-repo` to the latest stable
release of `guanghechen-kit-repo` in the configured registry. The installer
uses `--locked` for build dependencies and refuses to replace a symlink in
`$CARGO_HOME/bin`. Windows requires Rust and Cargo on `PATH` beforehand.
If only older versions are available, the step fails without downgrading.
Worktree sync remains a separate manual step.

## Worktree prerequisites

Setup neither creates nor updates the app worktrees listed in the
[worktree manifest](repo.md), except for two on Windows. Each of these steps
adds its worktree from this checkout when it is missing, then fast-forwards it
from `origin`:

- `config` prepares the `pwsh` worktree before copying its `profile.ps1` to
  `$PROFILE`.
- `codex` prepares the `codex` worktree at `CODEX_HOME` and generates its
  `config.toml` with `script/cli/sync.mjs` before the Codex installer writes
  under it.

No step fails without the other worktrees: the newsboat step skips `newsboat`,
and theme apply skips each app whose location is missing. Setup does not touch
the Neovim and bash worktrees: their manifest hooks build Neovim and install its
plugins, and run the bash `setup.bash` that hooks `~/.bash_profile` and
`~/.bashrc` up to the bash worktree.

The hooks need the tools that setup installs, and setup configures only the
worktrees that exist, so a fresh machine runs setup twice:

1. Run setup. It installs the toolchain. On Windows the `node` step fails, and
   with it `codex` and `theme`: a profile-less bootstrap has not loaded
   `fnm env`.
2. From a new shell, sync the worktree manifest with kit-repo. On Unix, source
   [setup/nix/bot/env.bash](../../setup/nix/bot/env.bash) first, since the new
   login shell may be fish before its worktree exists. On Windows, the `pwsh`
   profile that the first run installed loads `fnm env`.
3. Run setup again. Theme apply and newsboat find the new worktrees, and the
   Windows `node`, `codex`, and `theme` steps succeed.

## Failure and scope rules

Required failures abort immediately. Optional failures are collected, allow
later steps to continue, and make the final summary fail. Environment/app leaves
are generally optional; prerequisite checks are not.
The entrypoint declares the status of each step.

- [Bash step helper](../../setup/nix/bot/step.bash): ordinary leaf scripts run
  under isolated `bash -e -o pipefail`. Explicit in-place steps are used for
  environment refreshes whose changes must survive in the caller.
- [PowerShell step helper](../../setup/win/bot/step.ps1): steps run in child
  scopes within the setup process, so process environment changes persist.
  PowerShell and native-command errors terminate by default. Required failures
  throw with the original exit code in `Exception.Data["ExitCode"]`; expected
  nonzero probes opt out at their call sites. The entrypoint traps failures
  that reach it: recorded step failures exit with their code, and other
  failures print their message once and exit with the native code or 1.

Both helpers render flat sections containing independent step trees. The
entrypoints supply icons and labels; the helpers handle indentation, combined
output, and summaries. This presentation does not change failure semantics.

## Environment bootstrap

[setup/nix/bot/env.bash](../../setup/nix/bot/env.bash) sources the checked-in
[settings loader](../../env/setting.bash), then prepares available Homebrew,
Cargo, fnm, and Miniforge paths/hooks. It is sourced, rather than run as a child
process, when its environment changes are needed by later steps.

Windows persists its base environment before repository setup and then sources
[env/setting.ps1](../../env/setting.ps1).

Setup behavior is covered by `cli/setup-step*.test.mjs` with fixtures. Running
the actual setup entrypoints exercises machine mutations.
