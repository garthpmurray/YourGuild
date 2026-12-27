#!/usr/bin/env bash
# Uploads a release zip to CurseForge as a full release. Needs the API token in CF_API_KEY.
# usage: scripts/upload-curseforge.sh <version> <release.zip>
set -euo pipefail
version="${1:?usage: $0 <version> <release.zip>}"
zip="${2:?usage: $0 <version> <release.zip>}"
: "${CF_API_KEY:?is not set}"
root="$(dirname "$0")/.."
site=https://wow.curseforge.com
forever=88568 # CurseForge's game version type for WoW Forever

# From the zip, not the checkout: an older release may be for an older game version.
toc() { unzip -p "$zip" YourGuild/YourGuild.toc | sed -n "s/^## $1: *\([0-9]*\).*/\1/p"; }
project=$(toc X-Curse-Project-ID)
interface=$(toc Interface)
game=$((interface / 10000)).$((interface / 100 % 100)).$((interface % 100)) # 16001 is 1.60.1
: "${project:?YourGuild.toc has no X-Curse-Project-ID}"

versions=$(curl -sS --fail-with-body -H "X-Api-Token: $CF_API_KEY" "$site/api/game/wow/versions") || {
	echo "CurseForge did not list its game versions: $versions" >&2
	exit 1
}
id=$(jq -r --arg name "$game" --argjson type "$forever" '[.[] | select(.gameVersionTypeID == $type and .name == $name).id][0] // empty' <<<"$versions")
if [[ -z $id ]]; then
	echo "CurseForge has no WoW Forever version $game. It has: $(jq -r --argjson type "$forever" '[.[] | select(.gameVersionTypeID == $type).name] | join(", ")' <<<"$versions")" >&2
	exit 1
fi

notes=$("$root/scripts/release-notes.sh" "$version")
metadata=$(jq -n --arg name "$version" --arg notes "$notes" --argjson id "$id" \
	'{displayName: $name, changelog: $notes, changelogType: "markdown", gameVersions: [$id], releaseType: "release"}')
# No retry: a second try after a lost answer would upload the file twice.
result=$(curl -sS --fail-with-body -H "X-Api-Token: $CF_API_KEY" --form-string "metadata=$metadata" -F "file=@$zip" "$site/api/projects/$project/upload-file") || {
	echo "CurseForge refused the upload: $result" >&2
	exit 1
}
file=$(jq -er .id <<<"$result") || {
	echo "CurseForge's answer has no file id. Check the project's files before trying again: $result" >&2
	exit 1
}
echo "Uploaded $version for WoW Forever $game: file $file"
