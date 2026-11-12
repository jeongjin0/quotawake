#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
binary=${QUOTAWAKE_INSTALL_BINARY:-"$root/.build/release/quotawake"}
if [ ! -x "$binary" ]; then
  echo 'Build first: swift build -c release --product quotawake' >&2
  exit 1
fi
exec "$binary" install "$@"
