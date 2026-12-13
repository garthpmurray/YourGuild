#!/usr/bin/env bash
# Prints the version the addons share. Fails if their TOCs disagree, or one has no version.
set -euo pipefail
cd "$(dirname "$0")/.."

unversioned=$(grep -L '^## Version: [0-9]' YourGuild*/YourGuild*.toc || true) # the form bump-version.sh rewrites
if [[ -n $unversioned ]]; then
	echo "These TOC files need a '## Version: x.y.z' line: ${unversioned//$'\n'/, }" >&2
	exit 1
fi
versions=$(sed -n 's/^## Version: *\([^[:space:]]*\).*/\1/p' YourGuild*/YourGuild*.toc | sort -u)
if [[ ! $versions =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
	echo "The TOC files must all have the same x.y.z version; found: ${versions//$'\n'/, }" >&2
	exit 1
fi
echo "$versions"
