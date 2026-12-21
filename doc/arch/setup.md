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

## Worktree prerequisites

Setup neither creates nor updates the app worktrees listed in
[asset/repo.json](../../asset/repo.json), except for two on Windows. Each of
these steps adds its worktree from this checkout when it is missing, then
fast-forwards it from `origin`:

- `config` prepares the `pwsh` worktree before copying its `profile.ps1` to
  `$PROFILE`.
- `codex` prepares the `codex` worktree at `CODEX_HOME` and generates its
  `config.toml` with `script/cli/sync.mjs` before the Codex installer writes
  under it.

Prepare the others before running setup. On Unix, the optional `bash` step
fails without its worktree, since it runs `~/.config/bash/setup.bash`.

Other steps skip what is absent: the newsboat step skips `newsboat`, and theme
apply skips each app whose location is missing. Setup does not touch the Neovim
worktrees; their manifest hooks build them and install their plugins.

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
