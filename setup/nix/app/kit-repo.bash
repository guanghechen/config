#! /usr/bin/env bash

cargo_home="${CARGO_HOME:-$HOME/.cargo}"
if [[ "$cargo_home" != /* ]]; then
  printf 'CARGO_HOME must be an absolute path: %s\n' "$cargo_home" >&2
  exit 1
fi

## A symlink may point at a development build.
if [ -L "$cargo_home/bin/kit-repo" ]; then
  printf 'refusing to replace symlink: %s\n' "$cargo_home/bin/kit-repo" >&2
  exit 1
fi

cargo install --locked --root "$cargo_home" guanghechen-kit-repo
