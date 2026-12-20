#!/usr/bin/env bash
set -euo pipefail
here=$(cd -- "$(dirname -- "$0")" && pwd)
stock=/usr/share/omarchy/shell/plugins/dock
id=kuraeow.dock
plugins="$HOME/.config/omarchy/plugins"
target="$plugins/$id"
config="$HOME/.config/omarchy/shell.json"
case "${1:-}" in
  --brightness) shift; exec "$here/brightness.sh" --install "$@" ;;
  --reminders) shift; exec "$here/reminders.sh" --install "$@" ;;
  --folio) shift; exec "$here/folio.sh" --install "$@" ;;
  "") exec python3 "$here/installer.py" ;;
  --titlebars) exec "$here/titlebars.sh" --install ;;
  --dock|--check) ;;
  -h|--help) echo "Usage: ./install.sh [--dock|--titlebars|--folio [source-dir]|--reminders|--brightness|--check]"; exit 0 ;;
  *) echo "Usage: ./install.sh [--dock|--titlebars|--check|--folio|--reminders|--brightness]" >&2; exit 2 ;;
esac
[[ -f "$stock/manifest.json" ]] || { echo "Штатный док Omarchy не найден" >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cp -R "$stock" "$tmp/$id"
if ! (cd "$tmp/$id" && git apply --no-index --whitespace=nowarn "$here/dock.patch"); then
  echo "Патч несовместим с установленным доком. Настройки не изменены." >&2
  exit 1
fi
cp "$here/WindowSwitcher.qml" "$here/SnapPreview.qml" "$tmp/$id/"
jq -e --arg id "$id" '.id == $id and .omarchy.clonedFrom == "omarchy.dock"' "$tmp/$id/manifest.json" >/dev/null
if [[ $1 == --check ]]; then
  "$here/titlebars.sh" --check
  echo "Патч применился во временной папке."
  if [[ -d "$target" ]]; then
    diff -qr "$tmp/$id" "$target"
    "$here/dock-minimize.sh" --check
    "$here/desktop.sh" --check
    echo "Док, правило сворачивания и горячие клавиши совпадают с проектом."
  fi
  exit 0
fi
for cmd in omarchy-shell omarchy-plugin-list omarchy-plugin-enable omarchy; do
  command -v "$cmd" >/dev/null
done
omarchy-plugin-list --json | jq -e 'any(.[]; .id == "omarchy.dock")' >/dev/null
mkdir -p "$plugins" "$HOME/.local/state/$id"
backup=$(mktemp -d "$HOME/.local/state/$id/backup-XXXXXXXX")
echo "Резервная копия — $backup"
if [[ -f "$config" ]]; then cp -p "$config" "$backup/shell.json"; fi
if [[ -e "$target" || -L "$target" ]]; then
  mv -- "$target" "$backup/$id"
fi
cp -R "$tmp/$id" "$target"
omarchy-shell shell rescanPlugins >/dev/null
for attempt in {1..50}; do
  if omarchy-plugin-list --json | jq -e --arg id "$id" 'any(.[]; .id == $id)' >/dev/null; then break; fi
  sleep 0.1
done
omarchy-plugin-enable "$id"
"$here/dock-minimize.sh" --install
"$here/desktop.sh" --install
omarchy restart shell
for attempt in {1..50}; do
  if omarchy-plugin-list --json 2>/dev/null | jq -e --arg id "$id" '
    any(.[]; .id == $id and .enabled) and any(.[]; .id == "omarchy.dock" and (.enabled | not))' >/dev/null; then
    echo "Док $id включён."
    exit 0
  fi
  sleep 0.2
done
echo "Не удалось подтвердить включение $id. Проверьте omarchy plugin list." >&2
exit 1
