#!/usr/bin/env bash
# Called by desktop.sh for both installation and health checks.
set -euo pipefail
cd -- "$(dirname -- "$0")"
action=$1
build_dir=$2
shift 2
lib="$HOME/.local/lib/kuraeow.dock"
required=()
if [[ " $* " == *" snap "* || " $* " == *" smart "* ]]; then
  required+=(title-click)
fi
runtime=$(hyprctl -j version)
version=$(jq -er '.version' <<<"$runtime")
commit=$(jq -er '.commit' <<<"$runtime")
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Invalid Hyprland version: $version" >&2; exit 1; }
header="$(pkg-config --variable=prefix hyprland 2>/dev/null || true)/hyprland/src/version.h"
if [[ ! -r $header || $(pkg-config --modversion hyprland 2>/dev/null) != "$version" ]] ||
   [[ $(awk '$2=="GIT_COMMIT_HASH" {gsub(/"/,"",$3); print $3}' "$header") != "$commit" ]]; then
  echo "Hyprland $version ($commit) and installed headers do not match. Check packages and restart the session." >&2
  # A plain dock can run without native helpers. Never load a stale one.
  [[ ${#required[@]} == 0 && ! -e "$lib/surface-size-$version.so" ]] && exit 0
  if [[ $action == --compatible && -r $header ]]; then exit 75; fi
  exit 1
fi

if [[ $action == --compatible ]]; then exit 0; fi

current() {
  [[ -s $target && -f $target.sha256 ]] &&
    [[ $(<"$target.sha256") == "$key $(sha256sum < "$target" | cut -d' ' -f1)" ]]
}
if [[ $action == --check ]]; then
  loaded=$(hyprctl -j plugins list)
fi
for name in "${required[@]}" surface-size; do
  target="$lib/$name-$version.so"
  # The frame-size helper is optional on machines without a compiler.
  if [[ $name == surface-size && ! -e $target ]] && ! command -v g++ >/dev/null; then continue; fi
  key=$(cat "$name.cpp" "$header" | sha256sum | cut -d' ' -f1)
  if [[ $action == --check ]]; then
    current || { echo "$name is missing, modified or outdated. Run ./install.sh --dock." >&2; exit 1; }
    jq -e --arg id "kuraeow-$name" 'any(.[]; .name == $id)' <<<"$loaded" >/dev/null ||
      { echo "$name is not loaded in Hyprland. Check hyprctl configerrors." >&2; exit 1; }
  elif [[ $action == --install ]]; then
    if current; then continue; fi
    mkdir -p "$lib"
    g++ -std=c++23 -shared -fPIC -fno-gnu-unique $(pkg-config --cflags hyprland) \
      "$name.cpp" -o "$build_dir/$name.so"
    test -s "$build_dir/$name.so"
    if [[ -f $target ]]; then cp -p "$target" "$build_dir/previous-$name.so"; fi
    mv "$build_dir/$name.so" "$target"
    printf '%s %s\n' "$key" "$(sha256sum < "$target" | cut -d' ' -f1)" > "$target.sha256"
  else
    exit 2
  fi
done
