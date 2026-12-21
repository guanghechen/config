#! /usr/bin/env bash

## Worktree sync through kit-repo. Setup runs the copy Cargo installs at this
## exact version, never the one on PATH: a development build earlier on PATH
## may lack the flags used below.
GHC_KIT_REPO_VERSION=0.2.13

_ghc_cargo_home() {
  local cargo_home="${CARGO_HOME:-$HOME/.cargo}"
  case "$cargo_home" in
    /*) printf '%s\n' "$cargo_home" ;;
    *)
      printf 'CARGO_HOME must be an absolute path: %s\n' "$cargo_home" >&2
      return 1
      ;;
  esac
}

## Install the pinned version unless it is already there. A symlink usually
## points at a development build, so it is never replaced.
ghc_install_kit_repo() {
  local cargo_home bin installed
  cargo_home=$(_ghc_cargo_home) || return
  bin="$cargo_home/bin/kit-repo"
  if [ -L "$bin" ]; then
    printf 'refusing to replace symlink: %s\n' "$bin" >&2
    return 1
  fi
  if [ -x "$bin" ] && installed=$("$bin" --version) && [ "$installed" = "kit-repo $GHC_KIT_REPO_VERSION" ]; then
    printf '\e[93mkit-repo %s is already installed (skipped)\e[0m\n' "$GHC_KIT_REPO_VERSION"
    return 0
  fi
  cargo install --locked --version "=$GHC_KIT_REPO_VERSION" --root "$cargo_home" guanghechen-kit-repo || return
  installed=$("$bin" --version) || return
  if [ "$installed" != "kit-repo $GHC_KIT_REPO_VERSION" ]; then
    printf 'expected kit-repo %s at %s, found: %s\n' "$GHC_KIT_REPO_VERSION" "$bin" "$installed" >&2
    return 1
  fi
}

## Sync the worktrees of one edition from the checkout's manifest. Manifest
## paths expand against the checkout's parent, like every other setup path.
## The empty preset replaces the user's kit-repo preset, whose list options
## (such as --config) would otherwise be merged into this run.
ghc_sync_worktrees() {
  local checkout="$1" edition="$2" cargo_home probe
  cargo_home=$(_ghc_cargo_home) || return
  ## kit-repo lists worktrees with -z, which Git added in 2.36; older Git would
  ## fail every branch with an unknown-switch error instead.
  if ! probe=$(git -C "$checkout" worktree list --porcelain -z 2>&1 >/dev/null); then
    printf '%s\nkit-repo needs Git 2.36 or later (git worktree list -z); found: %s\n' \
      "$probe" "$(git --version)" >&2
    return 1
  fi
  XDG_CONFIG_HOME="${checkout%/*}" "$cargo_home/bin/kit-repo" sync \
    --preset-file "$checkout/asset/kit-repo.preset.json" \
    --config "$checkout/asset/repo.json" --edition "$edition" --in-edition-only
}
