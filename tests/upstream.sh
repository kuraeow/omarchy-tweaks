#!/usr/bin/env bash
# Inspect upstream files without running their installer or touching the desktop.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
src=$(realpath "$2")
case "$1" in
  omarchy)
    plugins="$src/shell/plugins"
    cp -R "$plugins/dock" "$tmp/dock"
    bash "$root/tests/layout.sh" "$src/bin"
    cp -R "$plugins/panels/monitor" "$tmp/monitor"
    (cd "$tmp/dock" && git apply --no-index "$root/tweaks/dock/dock.patch")
    (cd "$tmp/monitor" && git apply --no-index "$root/tweaks/brightness/brightness.patch")
    node "$root/tests/dock-pins.js" "$tmp/dock"
    grep -F 'function o.launch(command)' "$src/default/hypr/helpers.lua"
    grep -F 'hl.plugin.load(TITLEBARS)' "$src/default/hypr/workspace-modes.lua"
    grep -F 'shape = "tile"' "$src/default/hypr/workspace-modes.lua"
    jq -e '.id=="omarchy.reminders" and .entryPoints.overlay=="ReminderFlow.qml"' "$plugins/reminders/manifest.json"
    grep -F '"Reminder"' "$plugins/bar/widgets/Indicators.manifest.json"
    ;;
  folio)
    (cd "$src" && git apply --check "$root/tweaks/folio/folio.patch")
    expected=$(sed -n 's/^revision=//p' "$root/tweaks/folio/folio.sh")
    if [[ $(git -C "$src" rev-parse HEAD) != "$expected" ]]; then
      echo "Folio has changed. The patch applies, but review and test the new revision before updating the pin." >&2
      exit 1
    fi
    ;;
  *) exit 2 ;;
esac
