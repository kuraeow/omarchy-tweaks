#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
bindings="$HOME/.config/hypr/bindings.lua"
module="$HOME/.config/hypr/kuraeow-desktop.lua"
hook='require("hypr.kuraeow-desktop")'
state="$HOME/.local/state/kuraeow.dock"
# Keep the selection with the generated module. Older installs bundled all four.
features() {
  if [[ -f $module ]] && grep -Fxq "$hook" "$bindings"; then
    if grep -q '^-- omarchy-tweaks:' "$module"; then
      sed -n '1s/^-- omarchy-tweaks://p' "$module"
    else
      echo 'switcher show-desktop smart snap'
    fi
  fi
}
render() {
  local name
  for name in "$@"; do
    case $name in switcher|show-desktop|smart|snap) ;; *) return 2 ;; esac
  done
  echo "-- omarchy-tweaks:$*"
  cat desktop.lua
  for name in "$@" input; do
    printf '\n-- desktop/%s.lua\n' "$name"
    cat "desktop/$name.lua"
  done
}
case ${1:-} in
  --features) features; exit ;;
  --render) shift; render "$@"; exit ;;
  --check)
    grep -Fxq "$hook" "$bindings"
    read -ra opts <<< "$(features)"
    render "${opts[@]}" | cmp - "$module"
    exit ;;
  --install|--remove) ;;
  *) echo "Usage: ./desktop.sh --install|--check|--remove|--features" >&2; exit 2 ;;
esac
mkdir -p "$state"
backup=$(mktemp -d "$state/backup-desktop-XXXXXXXX")
echo "Резервная копия — $backup"
cp -p "$bindings" "$backup/"
if [[ -f "$module" ]]; then cp -p "$module" "$backup/"; fi
awk -v hook="$hook" '$0 != hook' "$bindings" > "$backup/new.lua"
if [[ $1 == --install ]]; then
  read -ra opts <<< "${TWEAK_FEATURES-$(features)}"
  render "${opts[@]}" > "$backup/new-module.lua"
  if command -v luac >/dev/null; then luac -p "$backup/new-module.lua"; fi
  version=$(pkg-config --modversion hyprland 2>/dev/null || true)
  lib="$HOME/.local/lib/kuraeow.dock"
  build() {
    local name=$1 target="$lib/$1-$version.so"
    [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
    # Changing a checkbox does not require rebuilding an unchanged module.
    local hash
    hash=$(sha256sum "$name.cpp" | cut -d' ' -f1)
    if [[ -s $target && -f $target.sha256 && $(<"$target.sha256") == "$hash" ]]; then return 0; fi
    command -v g++ >/dev/null || return 1
    g++ -std=c++23 -shared -fPIC -fno-gnu-unique $(pkg-config --cflags hyprland) \
      "$name.cpp" -o "$backup/$name.so" || return 1
    mkdir -p "$lib" || return 1
    if [[ -f $target ]]; then cp -p "$target" "$backup/previous-$name.so" || return 1; fi
    mv "$backup/$name.so" "$target" || return 1
    echo "$hash" > "$target.sha256"
  }
  if [[ " ${opts[*]} " == *" snap "* || " ${opts[*]} " == *" smart "* ]]; then
    if ! build title-click && [[ ! -s "$lib/title-click-$version.so" ]]; then
      echo "Для обработки заголовков нужны g++, pkg-config и заголовки Hyprland." >&2
      if [[ " ${opts[*]} " == *" snap "* ]]; then exit 1; fi
    fi
  fi
  build surface-size || echo "Без модуля surface-size восстановление не будет ждать нового кадра." >&2
  temp=$(mktemp "$module.XXXXXXXX")
  install -m644 "$backup/new-module.lua" "$temp"
  mv "$temp" "$module"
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
if [[ $1 == --remove && -f "$module" ]] && grep -Eq "^-- (omarchy-tweaks:|Window switching for the Omarchy dock)" "$module"; then mv "$module" "$backup/removed.lua"; fi
