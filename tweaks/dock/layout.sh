#!/usr/bin/env bash
# Hybrid is an opt-in for one numbered workspace. The native reader still
# sees a valid floating layout even when OmaTweaks is no longer installed.
set -euo pipefail
dir="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/workspace-layouts"
id=${2:-$(hyprctl activeworkspace -j | jq -er '.id')}
[[ $id =~ ^[1-9][0-9]*$ ]] || exit 1
file="$dir/$id.lua"
line="o.workspace_mode({ workspace = \"$id\", mode = \"floating\""
hybrid="$line, hybrid = true })"
current=$(omarchy-hyprland-workspace-layout-current "$id")
if [[ $current == floating && -f $file ]] && grep -Fxq "$hybrid" "$file"; then current=hybrid; fi
case ${1:-} in
  current) echo "$current"; exit ;;
  hybrid|floating|dwindle|scrolling) mode=$1 ;;
  *) exit 2 ;;
esac
if [[ $mode == hybrid || ($current == hybrid && $mode == floating) ]]; then
  [[ $current != "$mode" ]] || exit 0
  spec="$line })"
  if [[ $mode == hybrid ]]; then spec=$hybrid; fi
  mkdir -p "$dir"
  temp=$(mktemp "$dir/.layout-XXXXXXXX")
  trap 'rm -f -- "$temp"' EXIT
  printf '%s\n' "$spec" > "$temp"
  hyprctl eval "$spec" >/dev/null
  mv "$temp" "$file"
  omarchy-shell -q omarchy.workspaces refresh
  omarchy-shell -q omarchy.dock refresh
  [[ $mode != hybrid ]] || exit 0
else
  omarchy-hyprland-workspace-layout-toggle "$mode"
fi
if [[ $(omarchy-hyprland-workspace-layout-default) != "$mode" ]]; then
  omarchy-hyprland-workspace-layout-default "$mode"
fi
