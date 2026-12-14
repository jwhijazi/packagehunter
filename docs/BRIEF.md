# PackageHunter (candidate name — final name TBD before release)

A native Mac app that discovers the npm, shell, and Swift tools installed on
this Mac — the ones Finder → Applications never shows — so you can see,
search, and inspect everything actually installed.

Placeholder bundle ID: `com.jalal.packagehunter`, chosen only because
the template requires one; confirm or replace it (and the candidate name)
before the open-source DMG release.

## Replaces

Digging through `/Applications`, `which`, `npm ls -g`, and scattered `bin`
folders by hand to answer "is X installed on this Mac, and where?"

## Main jobs

1. Scan this Mac and list installed apps and commands that Finder hides:
   npm global packages, shell/PATH executables, and Swift-built binaries.
2. Search and filter the list by name, ecosystem (npm / shell / Swift), and
   source folder.
3. Inspect one entry: its path, kind, source folder, and whether it is a
   binary, script, or symlink.

## Data

- DiscoveredApp: name, kind, path, source folder, entry type
  (app bundle / binary / script / symlink)

## Shape

To be decided. Version one starts from the template's sidebar window
(sidebar, list, detail), macOS 26 or later. Local data. Works offline.
No accounts.

## System hooks

None in version one. Later ideas: menu-bar quick search, "reveal in Finder",
copy path.

## Reference

None.

## Look

Native Mac app with the system accent color (the template's accent picker
in Settings > Appearance stays). Sweet, easy-to-remember name and look to
be chosen later.

## Not in version one

- Installing, uninstalling, or updating any package
- Editing PATH, shell config, or npm config
- Accounts, sync, iCloud, telemetry, or analytics
- Windows/Linux builds and the notarized DMG release (later, open source)
