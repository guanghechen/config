# Worktree sync

[Architecture](../arch.md) · [Setup](setup.md) · [Settings](settings.md)

Setup prepares the application worktrees of this repository with `kit-repo`
(crate `guanghechen-kit-repo`) from [asset/repo.json](../../asset/repo.json).
This checkout supplies the manifest and the call; sync semantics, Git safety,
and hook execution belong to kit-repo.

## Invocation

[setup/nix/bot/repo.bash](../../setup/nix/bot/repo.bash) and
[setup/win/setup.ps1](../../setup/win/setup.ps1) run the same command with the
edition of their entrypoint. By hand on macOS:

```sh
XDG_CONFIG_HOME=~/.config ~/.cargo/bin/kit-repo sync \
  --preset-file ~/.config/guanghechen/asset/kit-repo.preset.json \
  --config ~/.config/guanghechen/asset/repo.json --edition osx --in-edition-only
```

- Binary: setup calls `$CARGO_HOME/bin/kit-repo` directly rather than resolving
  `PATH`, where a development build may come first. `CARGO_HOME` defaults to
  `~/.cargo` and must be absolute.
- Version: both scripts pin the same release and install it with
  `cargo install --locked` when the binary is missing or reports another
  version. A symlink at that path is taken for a development build and never
  replaced; setup fails instead.
- Manifest: this manifest is the only one loaded. An explicit `--config` skips
  the manifests under `~/.config/kit/repo/`, and `--preset-file` points at the
  empty [asset/kit-repo.preset.json](../../asset/kit-repo.preset.json) in place
  of `~/.config/kit/repo/preset.json`: kit-repo appends preset values to list
  options such as `--config`, so a user preset could add manifests, and their
  hooks, or change the run. `setting.json` there is not read, since the
  edition is explicit.
- Edition: `--in-edition-only` leaves worktrees outside the selected edition
  untouched.
- Paths: Unix setup sets `XDG_CONFIG_HOME` to the checkout's parent, so manifest
  paths agree with [src/env.mjs](../../src/env.mjs). Windows setup has already
  set it to `%USERPROFILE%\.config`, the parent of its checkout.
- Requirements: kit-repo 0.2.13 builds with Rust 1.99 or later, and lists
  worktrees with `git worktree list -z`, added in Git 2.36. Unix setup probes
  Git before the sync and stops with that message; an older toolchain fails
  in `cargo install` and needs `rustup update`.

Sync is fatal in setup, and kit-repo fails a branch rather than skipping it when
its path already exists as something else: a directory that is not a worktree of
this repository, such as a `~/.gemini` left by the Gemini CLI, or a worktree on
another branch. Move that directory aside and rerun setup.

To move to another release, change `GHC_KIT_REPO_VERSION` in `repo.bash` and
`$kitRepoVersion` in `setup.ps1`; `cli/setup-step.test.mjs` keeps them equal.

## Manifest

The manifest uses the kit-repo config format. Its `$schema` points, by a
relative path, at the kit-repo schema in the private kit checkout; that schema
only serves editors, and without the kit checkout an editor finds no schema.

Most worktree hooks run Node and the tmux worktree's hook runs Cargo, so setup
requires both before the sync.
