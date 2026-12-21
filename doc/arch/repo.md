# Worktree manifest

[Architecture](../arch.md) · [Setup](setup.md) · [Settings](settings.md)

[asset/repo.json](../../asset/repo.json) lists the application worktrees of this
repository: one branch per app, the editions that use it, its location, and its
`on.changed` / `on.synced` hooks. Locations default to `~/.config/<branch>`;
`gemini` lives at `~/.gemini`.

Setup does not read the manifest, so no hook runs from it. Apart from the
`pwsh` and `codex` worktrees, which Windows setup adds or fast-forwards, it
neither creates nor updates worktrees; [Setup](setup.md#worktree-prerequisites)
lists the worktrees its steps need. Three hooks have a setup counterpart: the
`nvim` step runs `script/build.mjs` in each Neovim worktree, theme apply runs
the herdr `script/sync.mjs`, and the Windows `codex` step runs the codex
`script/cli/sync.mjs`. The others, including this checkout's
`cli/sync-config-vscode.mjs`, the tmux status build, and the codex sync outside
Windows, run only when invoked by hand.

The manifest uses the kit-repo config format. Its `$schema` points, by a
relative path, at the kit-repo schema in the private kit checkout; that schema
only serves editors, and without the kit checkout an editor finds no schema.
