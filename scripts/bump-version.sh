#!/usr/bin/env bash
# Moves to the next version: the addons' TOCs, and the changelog's "## 0.0.0" heading. Prints the new version.
# usage: scripts/bump-version.sh <patch|minor|major>
set -euo pipefail
cd "$(dirname "$0")/.."

current=$(scripts/version.sh)
scripts/release-notes.sh 0.0.0 >/dev/null
IFS=. read -r major minor patch <<<"$current"
case "${1:-}" in
	major) new="$((major + 1)).0.0" ;;
	minor) new="$major.$((minor + 1)).0" ;;
	patch) new="$major.$minor.$((patch + 1))" ;;
	*) echo "usage: $0 <patch|minor|major>" >&2; exit 1 ;;
esac

perl -pi -e "s/^## Version: .*/## Version: $new/" YourGuild*/YourGuild*.toc
perl -pi -e "s/^## 0\.0\.0\$/## $new/" CHANGELOG.md
echo "$new"
