# Worktree manifest

[Architecture](../arch.md) · [Setup](setup.md) · [Settings](settings.md)

The application worktrees of this repository are listed in
`~/.config/kit/repo/repo.json`, the kit-repo manifest in the private kit
checkout; this checkout keeps no copy. It names one branch per app, the editions
that use it, its location, and its `on.changed` / `on.synced` hooks. Locations
default to `~/.config/<branch>`; `gemini` lives at `~/.gemini`.

Setup does not read the manifest, so no hook runs from it. Apart from the
`pwsh` and `codex` worktrees, which Windows setup adds or fast-forwards, it
neither creates nor updates worktrees; [Setup](setup.md#worktree-prerequisites)
lists the worktrees its steps need. Two hooks have a setup counterpart: theme
apply runs the herdr `script/sync.mjs`, and the Windows `codex` step runs the
codex `script/cli/sync.mjs`. The others run only when the manifest is synced by
hand, including the Neovim worktrees' build and plugin install
(`script/build.mjs` and `init-update.lua` with `NVIM_APPNAME` set to the
branch), the bash `setup.bash`, this checkout's `cli/sync-config-vscode.mjs`,
the tmux status build, and the codex sync outside Windows.
