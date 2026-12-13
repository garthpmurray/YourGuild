#!/usr/bin/env bash
# Builds the zip players install: the addon folders, each with the licence, and the README without its pictures.
# usage: scripts/build-zip.sh <out.zip>
set -euo pipefail
out="$(cd "$(dirname "${1:?usage: $0 <out.zip>}")" && pwd)/$(basename "$1")"
cd "$(dirname "$0")/.."

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
git archive HEAD YourGuild YourGuild_Professions YourGuild_Roster | tar -xf - -C "$tmp" # only committed files
for addon in "$tmp"/*/; do cp LICENSE "$addon"; done
grep -v '^!\[' README.md >"$tmp/README.md"
rm -f "$out"
(cd "$tmp" && zip -qrX "$out" .)
