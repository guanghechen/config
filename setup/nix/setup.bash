#! /usr/bin/env bash

repomain="$HOME/.config/guanghechen"
setup_nix="$repomain/setup/nix"

for prerequisite in sudo apt; do
  if ! command -v "$prerequisite" >/dev/null 2>&1; then
    printf "\e[91m  [setup preparation] unsupported platform: required command not found: %s (Debian/Ubuntu only).\e[0m\n" "$prerequisite" >&2
    exit 1
  fi
done

ghc_prepare_system() {
  sudo apt update &&
    sudo apt dist-upgrade -y &&
    sudo apt remove -y tmux &&
    sudo apt install -y curl git locales traceroute wget &&
    sudo apt install -y bash-completion build-essential libvips-dev unixodbc &&
    sudo apt install -y clangd colordiff file fontconfig libunwind8 net-tools vim &&
    sudo apt install -y wl-clipboard &&
    sudo apt autoremove -y &&
    sudo apt autoclean &&
    sudo locale-gen en_US.UTF-8 &&
    sudo update-locale LANG=en_US.UTF-8
}

ghc_bootstrap_repo() {
  if [ -e "$repomain/.git" ]; then
    git -C "$repomain" fetch origin || return 1
    git -C "$repomain" merge origin/guanghechen --ff-only || return 1
    return 0
  fi

  mkdir -p "$repomain" || return 1
  git clone https://github.com/guanghechen/config.git --branch=guanghechen "$repomain"
}

printf "\n\e[1;95m󰒓 setup\e[0m\n"
printf "\n\e[96m  [setup preparation] preparing...\e[0m\n"
if ! ghc_prepare_system; then
  printf "\e[91m  [setup preparation] FAILED. aborting.\e[0m\n"
  exit 1
fi
printf "\e[92m  [setup preparation] done.\e[0m\n"

printf "\n\e[96m  [setup repo] preparing...\e[0m\n"
if ! ghc_bootstrap_repo; then
  printf "\e[91m  [setup repo] FAILED to sync %s. aborting.\e[0m\n" "$repomain"
  exit 1
fi
printf "\e[92m  [setup repo] done.\e[0m\n"

source "$setup_nix/bot/step.bash" || {
  printf "\e[91m  [setup repo] step.bash is missing from %s. aborting.\e[0m\n" "$setup_nix/bot"
  exit 1
}

## Bootstrap
ghc_section "" bootstrap
ghc_step_in_place "" "runtime environment" source "$setup_nix/bot/env.bash"
if [ -z "${HOME_HOMEBREW:-}" ] || [ -w "$HOME_HOMEBREW/var/homebrew/locks" ]; then
  ghc_step_optional "" homebrew ghc_run_script "$setup_nix/bot/homebrew.bash"
else
  ghc_step_skip "" homebrew "lock directory is not writable"
fi

## Environment
ghc_section "" environment
ghc_step_optional "" rust ghc_run_script "$setup_nix/env/rust.bash"
ghc_step_optional "" miniforge ghc_run_script "$setup_nix/env/miniforge.bash"
ghc_step_optional "" bun ghc_run_script "$setup_nix/env/bun.bash"
ghc_step_optional "󰈺" fish ghc_run_script "$setup_nix/bot/fish.bash"
ghc_step_optional "" node ghc_run_script "$setup_nix/env/node.bash"
## Installers run in isolated shells, so refresh the entrypoint's PATH.
ghc_step_in_place "" "runtime environment" source "$setup_nix/bot/env.bash"

## Configuration
ghc_section "" configuration
source "$setup_nix/bot/repo.bash" || exit 1
## kit-repo and the tmux worktree's on.changed hook build with Cargo; most
## worktree hooks run Node.
ghc_step "" "cargo available" ghc_require cargo
ghc_step "" "node available" ghc_require node
ghc_step "󰏗" kit-repo ghc_install_kit_repo
## Without the synced worktrees there is no app config for any step below, so a
## sync failure aborts instead of joining the summary.
printf "\n"
ghc_sync_worktrees "$repomain" nix || exit $?
ghc_step_optional "" config ghc_run_script "$setup_nix/bot/config.bash"
ghc_step_optional "" bash ghc_run_script "$HOME/.config/bash/setup.bash"

## Applications
ghc_section "󱧺" applications
ghc_step_optional "" newsboat ghc_run_script "$setup_nix/app/newsboat.bash"
ghc_step_optional "" nvim ghc_run_script "$setup_nix/app/nvim.bash"
ghc_step_optional "" tmux ghc_run_script "$setup_nix/app/tmux.bash"
if [ "$GHC_ENV_PLATFORM" = "wsl" ]; then
  ghc_step_optional "" windows-terminal ghc_run_script "$setup_nix/app/windows-terminal.bash"
fi
ghc_step_optional "" font ghc_run_script "$setup_nix/bot/font-maple.bash"
ghc_step_optional "" theme node "$repomain/cli/theme.mjs" apply

ghc_step_summary
