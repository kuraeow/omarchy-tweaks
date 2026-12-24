#!/usr/bin/env bash
# Exercise the installed Omarchy commands against a disposable state directory.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export HOME="$tmp" XDG_STATE_HOME="$tmp/state" PATH="$tmp:/usr/bin"
mkdir -p "$tmp/dock"
bash "$root/tweaks/dock/prepare-layout.sh" "${1:-/usr/share/omarchy/bin}" "$tmp/dock"
cp "$root/tweaks/dock/layout.sh" "$tmp/dock/"
for cmd in current default; do
  cp -L "${1:-/usr/share/omarchy/bin}/omarchy-hyprland-workspace-layout-$cmd" "$tmp/omarchy-hyprland-workspace-layout-$cmd"
  chmod +x "$tmp/omarchy-hyprland-workspace-layout-$cmd"
done
for cmd in omarchy-restart-hyprctl omarchy-shell omarchy-notification-send omarchy-i18n; do
  ln -s /usr/bin/true "$tmp/$cmd"
done
cat >"$tmp/hyprctl" <<'MOCK'
#!/bin/bash
case $1 in
  activeworkspace) echo '{"id":2}' ;;
  workspaces) echo '[{"id":2,"windows":3},{"id":3,"windows":1},{"id":4,"windows":0}]' ;;
  clients) echo '[{"workspace":{"name":"special:minimized"},"tags":["omarchy-minimized-from-1"]}]' ;;
  getoption) echo '{"str":"dwindle"}' ;;
  plugin) echo '[{"name":"hyprbars"}]' ;;
  eval) echo "$2" >> "$HOME/applied";;
  *) exit 1 ;;
esac
MOCK
chmod +x "$tmp/hyprctl"
layout() { bash "$tmp/dock/layout.sh" "$@"; }
dir="$XDG_STATE_HOME/omarchy/workspace-layouts"
mkdir -p "$dir"
echo 'o.workspace_mode({ workspace = "4", mode = "scrolling" })' > "$dir/4.lua"
layout hybrid
[[ $(layout current 2) == hybrid && $(layout default) == hybrid ]]
[[ $(layout current 1) == dwindle && $(layout current 3) == dwindle ]]
[[ $(layout current 4) == hybrid && $(layout current 95) == hybrid ]]
layout hybrid
[[ $(wc -l < "$tmp/applied") == 1 ]]
# Workspace 3 now inherits Hybrid, then stays Hybrid when default becomes Floating.
unlink "$dir/3.lua"
layout floating
[[ $(layout current 2) == floating && $(layout default) == floating ]]
[[ $(layout current 3) == hybrid && $(layout current 4) == floating ]]
layout scrolling
[[ $(layout current 2) == scrolling && $(layout default) == scrolling ]]
[[ $(layout current 3) == hybrid && $(layout current 4) == scrolling ]]
