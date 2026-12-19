#!/bin/zsh
# Builds the release DMG: PackageHunter-<version>.dmg in dist/, plus a
# SHA-256 checksum. Signing follows build.sh (Developer ID when a
# certificate exists, otherwise ad hoc). Publish with:
#   gh release create v<version> dist/PackageHunter-<version>.dmg \
#     dist/PackageHunter-<version>.dmg.sha256 --title "PackageHunter <version>" -F CHANGELOG.md
set -euo pipefail
here=${0:A:h:h}
name="PackageHunter"
version=$(sed -n 's/.*CFBundleShortVersionString<\/key><string>\([^<]*\)<\/string>.*/\1/p' "$here/Info.plist.in" | head -1)
[[ -n "$version" ]] || { echo "could not read version from Info.plist.in"; exit 1; }

"$here/build.sh" >/dev/null
app="$HOME/Applications/$name.app"
codesign --verify --deep --strict "$app"

staging=$(mktemp -d)
trap 'rm -rf "$staging"' EXIT
cp -R "$app" "$staging/$name.app"
ln -s /Applications "$staging/Applications"

mkdir -p "$here/dist"
dmg="$here/dist/$name-$version.dmg"
hdiutil create -volname "$name" -srcfolder "$staging" -ov -format UDZO "$dmg" >/dev/null
hdiutil verify "$dmg" >/dev/null
(cd "$here/dist" && shasum -a 256 "$name-$version.dmg" > "$name-$version.dmg.sha256")
echo "built $dmg"
echo "checksum: $here/dist/$name-$version.dmg.sha256"
