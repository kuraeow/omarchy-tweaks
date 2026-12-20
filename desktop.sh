#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
bindings="$HOME/.config/hypr/bindings.lua"
module="$HOME/.config/hypr/kuraeow-desktop.lua"
hook='require("hypr.kuraeow-desktop")'
state="$HOME/.local/state/kuraeow.dock"
case ${1:-} in
  --check) grep -Fxq "$hook" "$bindings"; cmp desktop.lua "$module"; exit ;;
  --install|--remove) ;;
  *) echo "Usage: ./desktop.sh --install|--check|--remove" >&2; exit 2 ;;
esac
mkdir -p "$state"
backup=$(mktemp -d "$state/backup-desktop-XXXXXXXX")
echo "Резервная копия — $backup"
cp -p "$bindings" "$backup/"
if [[ -f "$module" ]]; then cp -p "$module" "$backup/"; fi
awk -v hook="$hook" '$0 != hook' "$bindings" > "$backup/new.lua"
if [[ $1 == --install ]]; then
  # The compositor plugin is optional. Only load builds matching Hyprland.
  version=$(pkg-config --modversion hyprland 2>/dev/null || true)
  if [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] && command -v g++ >/dev/null &&
      g++ -std=c++23 -shared -fPIC -fno-gnu-unique $(pkg-config --cflags hyprland) \
        title-click.cpp -o "$backup/title-click.so"; then
    mkdir -p "$HOME/.local/lib/kuraeow.dock"
    plugin="$HOME/.local/lib/kuraeow.dock/title-click-$version.so"
    if [[ -f "$plugin" ]]; then cp -p "$plugin" "$backup/previous.so"; fi
    mv "$backup/title-click.so" "$plugin"
  else
    echo "Без модуля заголовков сворачивание по клику работает только внутри окна." >&2
  fi
  if [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] && command -v g++ >/dev/null &&
      g++ -std=c++23 -shared -fPIC -fno-gnu-unique $(pkg-config --cflags hyprland) \
        surface-size.cpp -o "$backup/surface-size.so"; then
    mkdir -p "$HOME/.local/lib/kuraeow.dock"
    plugin="$HOME/.local/lib/kuraeow.dock/surface-size-$version.so"
    if [[ -f "$plugin" ]]; then cp -p "$plugin" "$backup/previous-surface.so"; fi
    mv "$backup/surface-size.so" "$plugin"
  else
    echo "Без модуля surface-size восстановление не будет ждать нового кадра." >&2
  fi
  install -m644 desktop.lua "$module"
  echo "$hook" >> "$backup/new.lua"
fi
if ! cat "$backup/new.lua" > "$bindings" || ! hyprctl reload || ! errors=$(hyprctl configerrors) || [[ -n $errors ]]; then
  cat "$backup/bindings.lua" > "$bindings"
  if [[ -f "$backup/kuraeow-desktop.lua" ]]; then cp -p "$backup/kuraeow-desktop.lua" "$module"; fi
  hyprctl reload
  hyprctl configerrors
  echo "Не удалось подключить сочетания клавиш. ${errors:-}" >&2
  exit 1
fi
if [[ $1 == --remove && -f "$module" ]] && cmp -s desktop.lua "$module"; then mv "$module" "$backup/removed.lua"; fi
