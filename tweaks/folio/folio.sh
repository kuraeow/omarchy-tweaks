#!/usr/bin/env bash
# Folio's sidebar and inspector are compiled into the app, outside the dock.
set -euo pipefail
here=$(cd -- "$(dirname -- "$0")" && pwd)
version=0.8.7
revision=ade02c9c91021435c20a1cafc5770debaf6e97b7
upstream=https://github.com/omacom/folio.git
if [[ ${1:-} == --check-upstream ]]; then
  latest=$(git ls-remote --tags --refs "$upstream" 'v*' |
    sed -nE 's|^.*refs/tags/v([0-9]+\.[0-9]+\.[0-9]+)$|\1|p' | sort -V | tail -1)
  [[ -n $latest ]] || { echo "Не удалось определить версию Folio." >&2; exit 1; }
  printf 'OmaTweaks: %s · Folio: %s\n' "$version" "$latest"
  if [[ $version != "$latest" ]]; then
    echo "Проверьте изменения перед обновлением патча: https://github.com/omacom/folio/compare/v$version...v$latest"
  fi
  exit 0
fi
target="$HOME/.local/bin/folio"
helper="$HOME/.local/lib/omatweaks/folio-login.py"
state="$HOME/.local/state/kuraeow.dock/folio"
login="${XDG_CONFIG_HOME:-$HOME/.config}/autostart/kuraeow-folio-mount.desktop"
login_entry() {
  sed "s|^Exec=folio |Exec=\"$target\" |" "$here/folio-mount.desktop"
}
if [[ -e $login || -L $login ]] && ! login_entry | cmp -s - "$login"; then
  echo "Не буду перезаписывать чужой файл $login." >&2
  exit 1
fi
owned() {
  [[ ! -L "$target" && -f "$state/installed.sha256" ]] &&
    sha256sum --check --status "$state/installed.sha256"
}
case ${1:-} in
  --remove)
    owned || { echo "Нет установленной копии или она изменена." >&2; exit 1; }
    for grant in "$state"/grants/*; do
      [[ -f $grant ]] || continue
      /usr/bin/python3 -I "$here/login-rule.py" disable "${grant##*/}"
    done
    "$here/folio-launchers.sh" --remove
    if [[ -f $helper ]]; then mv "$helper" "$state/login-rule-$(date +%s%N).py"; fi
    if [[ -f $login ]]; then mv "$login" "$state/login-$(date +%s%N).desktop"; fi
    mv "$target" "$state/folio-$(date +%s%N)"
    exit 0 ;;
  --check) owned && cmp "$helper" "$here/login-rule.py" && login_entry | cmp - "$login" && cmp "$here/folio.patch" "$state/installed.patch" && "$here/folio-launchers.sh" --check; exit $? ;;
  --install) ;;
  *) echo 'Usage: ./folio.sh --install [source-dir] | --check | --check-upstream | --remove' >&2; exit 2 ;;
esac
if [[ -e "$target" || -L "$target" ]] && ! owned; then
  echo "Не буду перезаписывать чужой файл $target." >&2
  exit 1
fi
if [[ -n ${2:-} ]]; then
  src=$(realpath "$2")
else
  patch_id=$(sha256sum "$here/folio.patch" | cut -c1-12)
  src="${XDG_CACHE_HOME:-$HOME/.cache}/kuraeow.dock/folio-$version-$patch_id"
  if [[ ! -d "$src/.git" ]]; then
    git clone --depth 1 --branch "v$version" "$upstream" "$src"
  fi
fi
cd "$src"
[[ $(git rev-parse HEAD) == "$revision" ]] || { echo "Нужен Folio $version" >&2; exit 1; }
if git diff --quiet HEAD && git apply --check "$here/folio.patch"; then
  git apply "$here/folio.patch"
fi
# Include the new QML file without staging anything in the user's checkout.
(
  index_dir=$(mktemp -d)
  trap 'rm -rf -- "$index_dir"' EXIT
  export GIT_INDEX_FILE="$index_dir/index"
  git read-tree HEAD
  git add -N -- src/PropertiesPane.qml src/DefaultAppPicker.qml
  git diff --default-prefix --abbrev=7 --no-ext-diff --no-color HEAD | cmp - "$here/folio.patch"
)
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=ON
cmake --build build -j"$(nproc --ignore=2)" --target folio test_places_disks
ctest --test-dir build -R '^test_places_disks$' --output-on-failure
mkdir -p "$(dirname "$target")" "$state"
tmp=$(mktemp "$target.XXXXXXXX")
install -Dm644 "$here/login-rule.py" "$helper"
install -m755 build/folio "$tmp"
mv -f "$tmp" "$target"
sha256sum "$target" > "$state/installed.sha256"
cp "$here/folio.patch" "$state/installed.patch"
login_entry > "$state/login.desktop"
desktop-file-validate "$state/login.desktop"
install -Dm644 "$state/login.desktop" "$login"
"$here/folio-launchers.sh" --install
echo "Folio установлен в $target. Откройте новое окно."
