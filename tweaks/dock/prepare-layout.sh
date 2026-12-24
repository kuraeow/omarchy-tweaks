#!/usr/bin/env bash
# Extend only the dock's local copies. Keep upstream busy-workspace and
# minimized-window handling, notifications, reloads and error checks.
set -euo pipefail
here=$(realpath "$(dirname "$0")")
for action in default toggle; do
  cp -L "$1/omarchy-hyprland-workspace-layout-$action" "$2/$action.sh"
done
cd "$2"
git apply --no-index "$here/layout.patch"
