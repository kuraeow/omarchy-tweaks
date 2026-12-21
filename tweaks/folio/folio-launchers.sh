#!/usr/bin/env bash
set -euo pipefail
entry="$HOME/.local/share/applications/folio.desktop"
bindings="$HOME/.config/hypr/bindings.lua"
state="$HOME/.local/state/kuraeow.dock/folio"
marker='# kuraeow.dock Folio'
if [[ -e $entry ]] && ! grep -Fxq "$marker" "$entry"; then
  echo "Уже существует пользовательский ярлык Folio." >&2
  exit 1
fi
launcher_block() {
  cat <<'LUA'
-- begin kuraeow.dock Folio
o.rebind("SUPER + SHIFT + F", "File manager", o.launch([["$HOME/.local/bin/folio"]]))
o.rebind("SUPER + ALT + SHIFT + F", "File manager (cwd)", o.launch([["$HOME/.local/bin/folio" "$(omarchy-cmd-terminal-cwd)"]]))
-- end kuraeow.dock Folio
LUA
}
if [[ $1 == --check ]]; then
  grep -Fxq "Exec=$HOME/.local/bin/folio %U" "$entry"
  launcher_block | cmp - <(sed -n '/^-- begin kuraeow.dock Folio$/,/^-- end kuraeow.dock Folio$/p' "$bindings")
  exit
fi
backup=$(mktemp -d "$state/launchers-XXXXXXXX")
cp -p "$bindings" "$backup/bindings.lua"
if [[ -e $entry ]]; then cp -p "$entry" "$backup/folio.desktop"; fi
sed '/^-- begin kuraeow.dock Folio$/,/^-- end kuraeow.dock Folio$/d' "$bindings" > "$backup/new.lua"
if [[ $1 == --install ]]; then
  { sed "s|^Exec=folio |Exec=$HOME/.local/bin/folio |" /usr/share/applications/folio.desktop; echo "$marker"; } > "$backup/new.desktop"
  desktop-file-validate "$backup/new.desktop"
  launcher_block >> "$backup/new.lua"
fi
cp "$backup/new.lua" "$bindings"
hyprctl reload
sleep 0.4
errors=$(hyprctl configerrors)
if [[ -n "$errors" ]]; then
  cp -p "$backup/bindings.lua" "$bindings"
  hyprctl reload
  echo "$errors" >&2
  exit 1
fi
if [[ $1 == --install ]]; then
  install -Dm644 "$backup/new.desktop" "$entry"
elif [[ -f $entry ]]; then
  mv "$entry" "$backup/removed.desktop"
fi
update-desktop-database "$HOME/.local/share/applications"
