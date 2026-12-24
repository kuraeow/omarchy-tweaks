#!/usr/bin/env bash
# The dock's private copies of the stock commands use the same storage as
# Omarchy. Without the tweak, Hybrid is still a usable floating layout.
set -euo pipefail
here=$(dirname "$0")
dir="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/workspace-layouts"
case $1 in
  current)
    id=${2:-$(hyprctl activeworkspace -j | jq -er '.id')}
    [[ $id =~ ^[1-9][0-9]*$ ]] || exit 1
    mode=$(omarchy-hyprland-workspace-layout-current "$id")
    file="$dir/$id.lua"
    if [[ ! -f $file ]]; then file="$dir/default.lua"; fi ;;
  default)
    mode=$(omarchy-hyprland-workspace-layout-default)
    file="$dir/default.lua" ;;
  hybrid|floating|dwindle|scrolling)
    bash "$here/toggle.sh" "$1"
    if [[ $(bash "$0" default) != "$1" ]]; then bash "$here/default.sh" "$1"; fi
    exit ;;
  *) exit 2 ;;
esac
if [[ $mode == floating && -f $file ]] && grep -Fq 'hybrid = true' "$file"; then
  mode=hybrid
fi
echo "$mode"
