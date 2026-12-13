#!/usr/bin/env bash
# Prints the version the addons share. Fails if their TOCs disagree.
set -euo pipefail
cd "$(dirname "$0")/.."

versions=$(sed -n 's/^## Version: *\([^[:space:]]*\).*/\1/p' YourGuild*/YourGuild*.toc | sort -u)
if [[ ! $versions =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
	echo "The TOC files must all have the same x.y.z version; found: ${versions//$'\n'/, }" >&2
	exit 1
fi
echo "$versions"
