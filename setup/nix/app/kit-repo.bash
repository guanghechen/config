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

## An older registry snapshot must not downgrade a Cargo-managed install.
installed=$(cargo install --list --color never --root "$cargo_home") || exit $?
requirement='*'
while read -r name version _; do
  if [ "$name" = guanghechen-kit-repo ]; then
    version="${version#v}"
    requirement=">=${version%:}"
    break
  fi
done <<< "$installed"

cargo install --locked --root "$cargo_home" --version "$requirement" guanghechen-kit-repo
