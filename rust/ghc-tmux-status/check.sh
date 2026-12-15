#!/usr/bin/env bash
set -euo pipefail

crate_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
repo_dir=$(cd "$crate_dir/../.." && pwd)
manifest="$crate_dir/Cargo.toml"

cargo fmt --manifest-path "$manifest" --check
# Unit tests plus the tmux integration targets under tests/ (session, lifecycle, ...).
cargo test --manifest-path "$manifest"
cargo clippy --manifest-path "$manifest" --all-targets -- -D warnings
bash -n "$repo_dir"/script/*.sh
node --test "$crate_dir/tests/build.test.mjs"
git -C "$repo_dir" diff --check
