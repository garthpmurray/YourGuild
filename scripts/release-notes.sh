#!/usr/bin/env bash
# Prints one version's section of CHANGELOG.md. Fails if it is missing or empty.
# usage: scripts/release-notes.sh <version>   (0.0.0 is the section for the next release)
set -euo pipefail
cd "$(dirname "$0")/.."

notes=$(awk -v heading="## $1" '/^## /{on = ($0 == heading); next} on' CHANGELOG.md)
if [[ -z ${notes//[[:space:]]/} ]]; then
	echo "CHANGELOG.md needs a '## $1' section that says what changed" >&2
	exit 1
fi
echo "$notes"
