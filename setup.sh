#!/usr/bin/env bash
# Bootstrap the managed copy. Keep interactive input separate from curl's pipe.
set -euo pipefail
main() {
  local repo=https://github.com/kuraeow/omatweaks.git
  local dir="$HOME/.local/share/omatweaks" bin="$HOME/.local/bin/omatweaks"
  if [[ -e $bin || -L $bin ]] && [[ ! -L $bin || $(readlink "$bin") != "$dir/omatweaks" ]]; then
    echo "OmaTweaks: $bin already exists." >&2
    exit 1
  fi
  mkdir -p "$(dirname "$dir")" "$(dirname "$bin")"
  if [[ ! -e $dir && ! -L $dir ]]; then
    git clone --branch main --single-branch "$repo" "$dir"
  elif [[ -L $dir || ! -d $dir/.git || $(git -C "$dir" config --get remote.origin.url) != "$repo" ]]; then
    echo "OmaTweaks: unexpected checkout at $dir." >&2
    exit 1
  else
    bash "$dir/omatweaks" --refresh
  fi
  [[ -x $dir/omatweaks ]] || exit 1
  if [[ ! -L $bin ]]; then ln -s "$dir/omatweaks" "$bin"; fi
  if [[ $# == 0 ]]; then
    exec "$bin" </dev/tty
  fi
  exec "$bin" "$@"
}
main "$@"
