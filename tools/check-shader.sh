#!/usr/bin/env bash
# Rebuild each shaders/*.frag.qsb from its source and compare it with the committed copy.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
status=0
for src in shaders/*.frag; do
  /usr/lib/qt6/bin/qsb --glsl "100es,120,150" --hlsl 50 --msl 12 -o "$tmp" "$src"
  if cmp -s "$tmp" "$src.qsb"; then echo "$src.qsb matches its source ($(/usr/lib/qt6/bin/qsb --version))"
  else echo "$src.qsb differs from a fresh build" >&2; status=1; fi
done
exit $status
