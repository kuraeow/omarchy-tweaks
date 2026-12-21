#!/usr/bin/env bash
set -euo pipefail
here=$(cd -- "$(dirname -- "$0")" && pwd)
id=kuraeow.monitor
stock=/usr/share/omarchy/shell/plugins/panels/monitor
target="$HOME/.config/omarchy/plugins/$id"
bindings="$HOME/.config/hypr/bindings.lua"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
case ${1:---check} in
  --install|--check|--remove) ;;
  *) echo "Usage: ./brightness.sh [--install|--check|--remove]" >&2; exit 2 ;;
esac
if [[ ${1:-} != --remove ]]; then
  cp -R "$stock" "$tmp/$id"
  (cd "$tmp/$id" && git apply --no-index "$here/brightness.patch")
  jq -e 'select(.id=="omarchy.monitor") | .omarchy.clonedFrom=.id |
    .id="kuraeow.monitor" | .name="Responsive display brightness"' "$stock/manifest.json" > "$tmp/$id/manifest.json"
  if [[ ${1:---check} == --check ]]; then
    if [[ -d "$target" ]]; then
      diff -qr "$tmp/$id" "$target"
      sed -n '/^-- begin kuraeow.monitor$/,/^-- end kuraeow.monitor$/p' "$bindings" | cmp - "$here/brightness.lua"
    fi
    exit 0
  fi
fi
mkdir -p "$HOME/.local/state/$id"
backup=$(mktemp -d "$HOME/.local/state/$id/backup-XXXXXXXX")
echo "Резервная копия — $backup"
cp -p "$bindings" "$HOME/.config/omarchy/shell.json" "$backup/"
sed '/^-- begin kuraeow.monitor$/,/^-- end kuraeow.monitor$/d' "$bindings" > "$tmp/bindings"
if [[ $1 == --install ]]; then
  if [[ -e "$target" ]]; then mv "$target" "$backup/"; fi
  cp -R "$tmp/$id" "$target"
  omarchy-shell shell rescanPlugins
  for attempt in {1..40}; do
    if omarchy-plugin-list --json | jq -e 'any(.[]; .id=="kuraeow.monitor")' >/dev/null; then break; fi
    sleep .15
  done
  omarchy-plugin-enable "$id"
  cat "$here/brightness.lua" >> "$tmp/bindings"
else
  omarchy-plugin-enable omarchy.monitor
  if [[ -d $target ]]; then mv "$target" "$backup/"; fi
  omarchy-shell shell rescanPlugins
fi
cat "$tmp/bindings" > "$bindings"
hyprctl reload
errors=$(hyprctl configerrors)
if [[ -n "$errors" ]]; then
  cat "$backup/bindings.lua" > "$bindings"
  hyprctl reload
  echo "$errors" >&2
  exit 1
fi
