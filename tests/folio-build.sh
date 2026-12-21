#!/usr/bin/env bash
# Build in a disposable checkout as an ordinary user. Never run an install target.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
folio=$root/tweaks/folio
revision=$(sed -n 's/^revision=//p' "$folio/folio.sh")
version=$(sed -n 's/^version=//p' "$folio/folio.sh")
[[ $revision =~ ^[0-9a-f]{40}$ && $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
git clone --depth 1 --branch "v$version" "${1:-https://github.com/omacom/folio.git}" "$tmp/src"
cd "$tmp/src"
[[ $(git rev-parse HEAD) == "$revision" ]] || { echo "Folio tag does not match pinned revision" >&2; exit 1; }
git apply "$folio/folio.patch"
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=ON
cmake --build build --parallel "${CMAKE_BUILD_PARALLEL_LEVEL:-2}"
export HOME="$tmp/home" XDG_CONFIG_HOME="$tmp/home/.config" XDG_DATA_HOME="$tmp/home/.local/share"
export XDG_CACHE_HOME="$tmp/home/.cache" XDG_STATE_HOME="$tmp/home/.local/state" QT_QPA_PLATFORM=offscreen
mkdir -p "$XDG_CONFIG_HOME" "$XDG_DATA_HOME"
dbus-run-session -- ctest --test-dir build -j2 --output-on-failure --no-tests=error --timeout 300
