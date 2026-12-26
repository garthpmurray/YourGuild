#!/usr/bin/env bash
# Builds the zip players install: the addon folders, each with the licence, and the README without its pictures.
# Nothing sits beside the folders: an addon manager would unpack it loose into the AddOns folder.
# usage: scripts/build-zip.sh <out.zip>
set -euo pipefail
out="$(cd "$(dirname "${1:?usage: $0 <out.zip>}")" && pwd)/$(basename "$1")"
cd "$(dirname "$0")/.."

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
git archive HEAD YourGuild YourGuild_Map YourGuild_Professions YourGuild_Roster YourGuild_Sources | tar -xf - -C "$tmp" # only committed files
for addon in "$tmp"/*/; do cp LICENSE "$addon"; done
grep -v '^!\[' README.md >"$tmp/YourGuild/README.md"
rm -f "$out"
(cd "$tmp" && zip -qrX "$out" .)
