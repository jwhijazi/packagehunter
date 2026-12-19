#!/usr/bin/env bash
# PackageHunter installer: downloads the latest release DMG from GitHub,
# installs the app into ~/Applications, clears the quarantine flag (the
# build is ad-hoc signed, not notarized yet), links the CLI, and opens
# the app. Override the source repo with PH_REPO=owner/name.
set -euo pipefail

REPO="${PH_REPO:-jwhijazi/packagehunter}"
APP="PackageHunter"
DEST="$HOME/Applications"

api="https://api.github.com/repos/$REPO/releases/latest"
url=$(curl -fsSL "$api" | grep -o '"browser_download_url": *"[^"]*\.dmg"' | head -1 | sed 's/.*: *"//; s/"$//')
if [[ -z "$url" ]]; then
  echo "error: could not find a .dmg in the latest release of $REPO" >&2
  exit 1
fi

tmp=$(mktemp -d)
cleanup() { hdiutil detach "$tmp/mnt" >/dev/null 2>/dev/null 2>&1 || true; rm -rf "$tmp"; }
trap cleanup EXIT

echo "Downloading $url"
curl -fL "$url" -o "$tmp/app.dmg"

echo "Installing $APP to $DEST"
mkdir -p "$DEST" "$tmp/mnt"
hdiutil attach -nobrowse -readonly "$tmp/app.dmg" -mountpoint "$tmp/mnt" >/dev/null 2>/dev/null
pkill -x "$APP" 2>/dev/null || true
rm -rf "$DEST/$APP.app"
cp -R "$tmp/mnt/$APP.app" "$DEST/$APP.app"
hdiutil detach "$tmp/mnt" >/dev/null 2>/dev/null

# Ad-hoc signed, not yet notarized: Gatekeeper would quarantine a
# downloaded copy, so clear that flag for this local install.
xattr -dr com.apple.quarantine "$DEST/$APP.app" 2>/dev/null || true

mkdir -p "$HOME/.local/bin"
ln -sf "$DEST/$APP.app/Contents/MacOS/$APP" "$HOME/.local/bin/packagehunter"

echo "Installed. Launching ${APP}..."
open "$DEST/$APP.app"
