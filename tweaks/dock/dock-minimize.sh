#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
config="$HOME/.config/hypr/looknfeel.lua"
state="$HOME/.local/state/kuraeow.dock"
case ${1:-} in
  --install|--check|--remove) ;;
  *) echo "Usage: ./dock-minimize.sh --install|--check|--remove" >&2; exit 2 ;;
esac
[[ -f "$config" ]] || { echo "Не найден $config" >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
# Refuse to replace a partial or hand-edited block.
begin=$(head -1 dock-minimize.lua)
end=$(tail -1 dock-minimize.lua)
sed -n "/^$begin$/,/^$end$/p" "$config" > "$tmp/current"
if grep -Fxq -e "$begin" -e "$end" -- "$config"; then
  cmp -s dock-minimize.lua "$tmp/current" && [[ $(grep -Fxc -- "$end" "$config") == 1 ]] || {
    echo "Проверьте изменённый блок сворачивания в $config" >&2; exit 1;
  }
  [[ $1 == --remove ]] || exit 0
  sed "/^$begin$/,/^$end$/d" "$config" > "$tmp/new"
else
  [[ $1 != --remove ]] || exit 0
  [[ $1 != --check ]] || { echo "Правило сворачивания не установлено" >&2; exit 1; }
  # Adopt the original unmarked rule only when it matches exactly at EOF.
  sed '1d;$d' dock-minimize.lua > "$tmp/original"
  lines=$(wc -l < "$tmp/original")
  if tail -n "$lines" "$config" | cmp -s - "$tmp/original"; then
    head -n "-$lines" "$config" > "$tmp/new"
  else
    cp "$config" "$tmp/new"
  fi
  if [[ -s "$config" && -n $(tail -c 1 "$config") ]]; then printf '\n' >> "$tmp/new"; fi
  cat dock-minimize.lua >> "$tmp/new"
fi
mkdir -p "$state"
backup=$(mktemp -d "$state/backup-minimize-XXXXXXXX")
cp -p "$config" "$backup/looknfeel.lua"
echo "Резервная копия — $backup"
if ! cat "$tmp/new" > "$config" || ! hyprctl reload || ! errors=$(hyprctl configerrors) || [[ -n $errors ]]; then
  cat "$backup/looknfeel.lua" > "$config"
  hyprctl reload
  hyprctl configerrors
  echo "Правило не применилось. Конфигурация восстановлена. ${errors:-}" >&2
  exit 1
fi
