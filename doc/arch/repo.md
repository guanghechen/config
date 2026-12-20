# Worktree sync

[Architecture](../arch.md) · [Setup](setup.md) · [Settings](settings.md)

[cli/repo.mjs](../../cli/repo.mjs) prepares the application worktrees of this
repository from [asset/repo.json](../../asset/repo.json). Setup runs it with the
edition of its entrypoint; running it by hand takes the same explicit edition:

```sh
node ~/.config/guanghechen/cli/repo.mjs sync --edition osx
```

It only manages branches of this checkout's `origin`. Other repositories are out
of scope.

## Manifest

```json
{
  "template": "${XDG_CONFIG_HOME}/${BRANCH}",
  "branches": [
    { "branch": "bat", "editions": ["nix", "nix-remote", "osx", "win"] },
    { "branch": "gemini", "editions": ["nix", "osx", "win"], "location": "${HOME}/.gemini" },
    {
      "branch": "tmux",
      "editions": ["nix", "nix-remote", "osx"],
      "on": { "changed": [{ "cwd": "rust/ghc-tmux-status", "run": "cargo build --release" }] }
    }
  ]
}
```

- `template` gives every branch its path; `location` replaces it for one branch.
  Both expand `${HOME}`, `${XDG_CONFIG_HOME}`, and `${BRANCH}` and must yield an
  absolute path. `HOME` and `XDG_CONFIG_HOME` derive from this checkout's
  location in [src/env.mjs](../../src/env.mjs), not from the process environment.
- `editions` is the non-empty set of editions that include the branch. A run
  selects the branches of one edition and ignores the rest, even when their
  worktrees exist.
- `on.changed` and `on.synced` list steps. A step is a command string, or
  `{ "cwd", "run" }` with `cwd` relative to the worktree and inside it.
- The whole manifest is validated before any Git command: unknown fields,
  invalid editions, duplicate branches, unknown variables, and selected paths
  that are equal or nested are errors.

## Sync

1. Fetch `origin` once in this checkout, then prune worktree registrations whose
   directories are gone. A failed fetch stops the run.
2. Process the selected branches in manifest order. A branch failure is reported
   and does not stop later branches.
   - A missing path gets a worktree: an existing local branch is checked out by
     name, otherwise a tracking branch is created from
     `refs/remotes/origin/<branch>`, so a tag with the same name never yields a
     detached HEAD. The checked-out branch is verified afterwards.
   - An existing path must be the top level of a worktree of this repository on
     the expected branch. Anything else is skipped with a warning and left
     untouched.
   - The worktree is compared with `origin/<branch>`: equal is synced, behind is
     fast-forwarded, ahead is skipped with a warning, and diverged fails.
   - Tracked changes block the update and hooks: the branch is skipped with a
     warning unless it is behind, in which case it fails.
3. A created or fast-forwarded worktree runs `on.changed`, then `on.synced`; an
   up-to-date one runs `on.synced`; others run nothing. Steps run in order
   through the platform shell (`/bin/sh -c`, `cmd.exe /d /s /c`) without stdin,
   their output going straight to the terminal. The first failing step fails the
   branch and skips the remaining steps.

Before starting any Git command, the CLI removes the repository-local Git
variables listed by `git rev-parse --local-env-vars` (`GIT_DIR`,
`GIT_WORK_TREE`, and so on), so a run started from a Git hook still targets
these worktrees.

The exit status is `0` when every selected branch synced or only warned, `1`
when the manifest is invalid, the fetch fails, or a branch fails, and `2` for
usage errors such as a missing `--edition`.

## Not covered

Links, platform overlays, other repositories, branch selectors, dry runs, and
maintenance of worktrees outside the selected edition are not supported.
Private repositories are synchronized outside this checkout.
