#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
id=kuraeow.reminders
stock=/usr/share/omarchy/shell/plugins/reminders
target="$HOME/.config/omarchy/plugins/$id"
agenda=kuraeow.agenda
panel="$HOME/.config/omarchy/plugins/$agenda"
bindings="$HOME/.config/hypr/bindings.lua"
lib="$HOME/.local/lib/$id"
service=kuraeow-reminders.service
units="$HOME/.config/systemd/user"
if [[ ${1:-} == --remove ]]; then exec python3 -B reminders/uninstall.py; fi
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir "$tmp/$id" "$tmp/$agenda"
cp reminders/panel.json "$tmp/$agenda/manifest.json"
cp -R reminders/{Agenda.qml,i18n} "$tmp/$agenda/"
jq -e 'select(.id=="omarchy.reminders" and .entryPoints.overlay=="ReminderFlow.qml") |
  .omarchy.clonedFrom=.id | .id="kuraeow.reminders" | .name="Persistent reminders" |
  .author="kuraeow" | .description="Set reminders by delay or local date and time"'   "$stock/manifest.json" > "$tmp/$id/manifest.json"
cp -R reminders/{ReminderFlow.qml,i18n} "$tmp/$id/"
python3 -c 'import ast; ast.parse(open("reminders/remind.py").read())'
for f in reminders/i18n/*.json; do jq -e . "$f" >/dev/null; done
case ${1:---check} in
  --check)
    if [[ -d "$target" ]]; then
      diff -qr "$tmp/$id" "$target"
      diff -qr "$tmp/$agenda" "$panel"
      cmp reminders/remind.py "$lib/remind.py"
      cmp "reminders/$service" "$units/$service"
      grep -Fqx 'o.rebind("SUPER + CTRL + ALT + R", "Show reminders", "omarchy-shell kuraeow.agenda toggle")' "$bindings"
      systemctl --user is-enabled "$service"
    fi
    exit 0 ;;
  --install) ;;
  *) echo 'Usage: ./reminders.sh [--check|--install|--remove]' >&2; exit 2 ;;
esac
mkdir -p "$HOME/.local/state/$id" "$lib" "$units" "$(dirname "$target")"
backup=$(mktemp -d "$HOME/.local/state/$id/backup-XXXXXXXX")
echo "Резервная копия — $backup"
for f in "$bindings" "$HOME/.config/omarchy/shell.json" "$lib/remind.py" "$units/$service"; do
  if [[ -f "$f" ]]; then cp -p "$f" "$backup/"; fi
done
original="$HOME/.local/state/$id/indicators.json"
if [[ ! -e "$original" && ! -d "$panel" ]]; then
  jq '[.bar.layout[][] | select(.id=="omarchy.indicators")][0] | (.items // .indicators // null)' "$HOME/.config/omarchy/shell.json" > "$original"
fi
install -m 644 reminders/remind.py "$lib/"
install -m 644 "reminders/$service" "$units/"
systemctl --user daemon-reload
systemctl --user enable --now "$service"
if [[ -e "$target" ]]; then mv "$target" "$backup/"; fi
if [[ -e "$panel" ]]; then mv "$panel" "$backup/"; fi
cp -R "$tmp/$agenda" "$panel"
cp -R "$tmp/$id" "$target"
omarchy-shell shell rescanPlugins
for attempt in {1..50}; do
  if omarchy-plugin-list --json | jq -e --arg id "$id" 'any(.[]; .id == $id) and any(.[]; .id == "kuraeow.agenda")' >/dev/null; then break; fi
  sleep 0.1
done
omarchy-plugin-enable "$id"
omarchy-plugin-list --json | jq -e --arg id "$id" 'any(.[]; .id==$id and .enabled) and any(.[]; .id=="omarchy.reminders" and (.enabled|not))'
omarchy-plugin-enable "$agenda" --section centerBegin
# Preserve the user's other indicators and avoid a second reminder icon.
items=$(jq -c '[.bar.layout[][] | select(.id=="omarchy.indicators")][0] |
  (.items // .indicators // [])' "$HOME/.config/omarchy/shell.json")
if [[ "$items" == '[]' ]]; then
  items=$(jq -c '[.barWidget.schema[] | select(.key=="items") | .options[].value]' \
    /usr/share/omarchy/shell/plugins/bar/widgets/Indicators.manifest.json)
fi
filtered=$(jq -c 'map(select((if type=="object" then .id else . end) != "Reminder"))' <<<"$items")
if [[ "$items" != "$filtered" && "$filtered" != '[]' ]]; then
  omarchy bar set omarchy.indicators items "$filtered" --json
fi
if ! grep -qF 'kuraeow.agenda' "$bindings"; then
  cat >> "$bindings" <<'LUA'

-- kuraeow.agenda
o.rebind("SUPER + CTRL + ALT + R", "Show reminders", "omarchy-shell kuraeow.agenda toggle")
LUA
fi
hyprctl reload
errors=$(hyprctl configerrors)
if [[ -n $errors ]]; then echo "$errors" >&2; exit 1; fi
