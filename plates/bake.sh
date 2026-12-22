#!/bin/sh
# Renders the two plates the game shows: the machine up close, and the room around it. The frames
# must match NEAR and FAR in native/tube.metal.inc. Pass a sample count for a quick preview.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -O plates/bake.swift -o "$work/bake"
"$work/bake" . "$work/near" -13.7 -13.3 27.4 24.2 3836 "${1:-1100}"
"$work/bake" . "$work/far" -26 -22 52 42 2080 "${1:-1100}"
mv "$work/near.heic" "$work/far.heic" native/
