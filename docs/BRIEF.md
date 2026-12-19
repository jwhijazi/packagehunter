# PackageHunter (candidate name — final name TBD before release)

A native Mac app that discovers the npm, shell, and Swift tools installed on
this Mac — the ones Finder → Applications never shows — so you can see,
understand, search, and maintain everything actually installed: its size,
version, location, and dependencies, with updates checked and npm packages
removed or updated in one click.

Bundle ID: `com.jwhijazi.packagehunter` (settled for the 1.0 release), chosen because
the template requires one; confirm or replace it (and the candidate name)
before the open-source DMG release.

## Replaces

Digging through `/Applications`, `which`, `npm ls -g`, and scattered `bin`
folders by hand to answer "is X installed on this Mac, where, how big, what
version, and what does it need?" — and running manager commands from memory
to update or remove it.

## Main jobs

1. Scan this Mac and list installed apps and commands that Finder hides:
   npm global packages, shell/PATH executables, and Swift-built binaries.
2. Search and filter the list by name, ecosystem (npm / shell / Swift), and
   source folder.
3. Understand one app: its path and source folder, entry type, size on
   disk, current version, full dependency tree (transitively), what it
   needs to run (node, python, …), and what else depends on it.
4. Check for updates: compare the installed version with the latest
   version out there, on demand.
5. Maintain npm packages (first managed ecosystem): one-click update,
   and one-click complete removal after a confirmation that lists the
   exact files that will go. Core apps — foundation tools such as brew,
   node, and npm itself — are marked, may be updated, but are never
   removable from here. Other ecosystems are discover-only for now.

## Data

- DiscoveredApp: name, kind, path, source folder, entry type
  (app bundle / binary / script / symlink), version, size on disk,
  dependency tree

## Shape

To be decided. Version one starts from the template's sidebar window
(sidebar, list, detail), macOS 26 or later. Local data. No accounts.
Offline except when you explicitly check for or apply an update.

## System hooks

None in version one. Later ideas: menu-bar quick search, "reveal in Finder",
copy path, a CLI. Updating/removing npm packages runs the `npm` manager
command from inside the app (in a later milestone).

## Reference

None.

## Look

Native Mac app with the system accent color (the template's accent picker
in Settings > Appearance stays). Sweet, easy-to-remember name and look to
be chosen later.

## Not in version one

- Installing brand-new packages (browsing a registry/store is out;
  managing what is already found is in)
- Managing non-npm ecosystems: Homebrew and Swift packages are
  discover-only until a later milestone each
- Deleting files by hand for shell/Swift binaries (no manager owns them)
- Editing PATH, shell config, or npm config
- Accounts, sync, iCloud, telemetry, or analytics
- Windows/Linux builds and the notarized DMG release (later, open source)
