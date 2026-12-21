#! /usr/bin/env bash

source "$HOME/.config/guanghechen/setup/nix/bot/env.bash"

prefer_tmux_version="${GHC_APP_EDITION_TMUX:-latest}"
case "$prefer_tmux_version" in
  latest | nightly)
    if ! command -v brew &>/dev/null; then
      printf "\e[93mHomebrew is not installed (skipped tmux installation)\e[0m\n"
    elif [ -n "${HOME_HOMEBREW:-}" ] && [ ! -w "$HOME_HOMEBREW/var/homebrew/locks" ]; then
      printf "\e[93mHomebrew lock directory is not writable (skipped tmux installation)\e[0m\n"
    elif [ "$prefer_tmux_version" = "nightly" ]; then
      printf "\e[96minstalling nightly tmux...\e[0m\n"
      if brew list --versions tmux 2>/dev/null | rg -q '(^|[[:space:]])HEAD-'; then
        brew upgrade -y --fetch-HEAD tmux
      else
        brew install -y --HEAD --fetch-HEAD tmux
      fi
    else
      printf "\e[96minstalling latest tmux...\e[0m\n"
      brew install -y tmux
    fi
    ;;
  manual)
    if [ -n "$ROOT_SOURCECODES" ]; then
      root_tmux="$ROOT_SOURCECODES/github/tmux/tmux"
      mkdir -p "$root_tmux"

      if [ -e "$root_tmux/.git" ]; then
        git -C "$root_tmux" pull origin master
      else
        git clone https://github.com/tmux/tmux "$root_tmux"
      fi

      if [ "$(uname -s)" = "Linux" ]; then
        sudo apt install -y bison libevent-dev libncurses5-dev libncursesw5-dev
        cd "$root_tmux" || exit 1
        sh autogen.sh
        ./configure
        make
      else
        printf "\e[93mmanual build is only for Linux/WSL (skipped)\e[0m\n"
      fi
    else
      printf "\e[93mROOT_SOURCECODES is not set (skipped manual tmux build)\e[0m\n"
    fi
    ;;
  *)
    printf "\e[91minvalid edition: %s\e[0m\n" "$prefer_tmux_version" >&2
    exit 1
    ;;
esac
