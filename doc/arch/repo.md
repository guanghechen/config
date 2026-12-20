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

The manifest uses the kit-repo config format, so its `$schema` can point, by a
relative path, at the kit-repo schema in the private kit checkout. That schema
only serves editors; the sync reads nothing from kit, and without the kit
checkout an editor simply finds no schema.

```json
{
  "$schema": "../../kit/repo/schema/config.schema.json",
  "repos": [
    {
      "name": "config",
      "worktree": {
        "remote": "https://github.com/guanghechen/config.git",
        "template": "${XDG_CONFIG_HOME}/${BRANCH}",
        "main": "guanghechen"
      },
      "branches": [
        { "branch": "guanghechen", "editions": ["nix", "nix-remote", "osx", "win"] },
        { "branch": "gemini", "editions": ["nix", "osx", "win"], "location": "${HOME}/.gemini" },
        {
          "branch": "tmux",
          "editions": ["nix", "nix-remote", "osx"],
          "on": { "changed": { "steps": [{ "cwd": "rust/ghc-tmux-status", "run": "cargo build --release" }] } }
        }
      ]
    }
  ]
}
```

- `repos` holds exactly one repository: this checkout. `worktree.remote` is the
  URL its `origin` must have, `worktree.main` the branch it must be on, and
  `main` must also be listed among the branches.
- `template` gives every branch its path; `location` replaces it for one branch.
  Both expand `${HOME}`, `${XDG_CONFIG_HOME}`, and `${BRANCH}` and must yield an
  absolute path. `HOME` and `XDG_CONFIG_HOME` derive from this checkout's
  location in [src/env.mjs](../../src/env.mjs), not from the process environment.
- `editions` is the non-empty set of editions that include the branch. A run
  selects the branches of one edition and ignores the rest, even when their
  worktrees exist.
- `on.changed.steps` and `on.synced.steps` hold one step or a list of steps. A
  step is a command string, or `{ "cwd", "run" }` with `cwd` relative to the
  worktree and inside it. Since one manifest serves every edition, `cwd` may not
  start with `/`, `\`, or a drive prefix such as `C:`, nor contain a `..`
  segment in either path style.
- The whole manifest is validated before any Git command. Invalid editions,
  duplicate branches, unknown variables, and selected paths that are equal or
  nested are errors, and so are kit-repo features this tool does not implement:
  other repositories, plain clones, repository-level hooks or editions, links,
  and the `failed` event.

## Sync

1. Check that this checkout's `origin`, as configured rather than as
   `url.<base>.insteadOf` rewrites it, is `worktree.remote` apart from a trailing
   `.git`, and that the checkout is on `worktree.main`. Then fetch `origin` once
   with `--prune`, so branches deleted there stop reading as synced. A mismatch
   or a failed fetch stops the run before any worktree changes.
2. Process the selected branches in manifest order. A branch failure is reported
   and does not stop later branches.
   - A missing path gets a worktree: an existing local branch is checked out by
     name, otherwise a tracking branch is created from
     `refs/remotes/origin/<branch>`, so a tag with the same name never yields a
     detached HEAD. The checked-out branch is verified afterwards. If the path
     is still registered because its directory was deleted by hand, that one
     registration is removed first: a locked one fails the branch, and a
     directory that came back meanwhile skips it. Other registrations are never
     pruned, so a worktree on a disk that is unmounted for now keeps its
     administrative data.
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
   their output going straight to the terminal. A step directory whose real path
   leaves the worktree, such as through a symlink, fails the step. The first
   failing step fails the branch and skips the remaining steps.

Before starting any Git command, the CLI removes the repository-local Git
variables listed by `git rev-parse --local-env-vars` (`GIT_DIR`,
`GIT_WORK_TREE`, and so on), so a run started from a Git hook still targets
these worktrees. Every git process starts in this checkout and names its target
with `-C`: Windows looks for a bare `git` in the start directory before `PATH`,
and a target not yet confirmed as a worktree of this repository may contain
anything. Report lines and error messages show control characters as U+FFFD.
The URLs and git messages they quote hide their user information, and a quoted
git message stops after 4096 characters.

The exit status is `0` when every selected branch synced or only warned, `1`
when the manifest is invalid, the checkout does not match it, the fetch fails,
or a branch fails, and `2` for usage errors such as a missing `--edition`.

## Not covered

Links, platform overlays, other repositories, branch selectors, dry runs, and
maintenance of worktrees outside the selected edition are not supported.
Private repositories are synchronized outside this checkout.

Known limits, each involving only this user's own processes or trusted content:
the fetch uses the refspec configured for `origin`; the fast-forward merges
`origin/<branch>` by name, without pinning the commit it compared or checking
the branch again; and step output reaches the terminal unfiltered, like any
program a step runs.
