# PackageHunter stories

From `docs/BRIEF.md`. Terms follow `docs/GLOSSARY.md`. Snapshot pages are
the sidebar page ids the template's snapshot mode captures (`all`, …).

Brief coverage: main job 1 (scan) → S-002–S-005, S-007 · main job 2
(search/filter) → S-009, S-010 · main job 3 (inspect) → S-006.

## M1 — Core loop: scan, list, inspect

### S-001 Rename Item to DiscoveredApp
As the user, I see "All Apps" instead of the template's "All Items", and
each row is a found app, not a to-do.
Screens: all-light.png, all-dark.png (seeded)
Acceptance:
- [unit] DiscoveredApp stores name, kind, path, sourceFolder, entryType,
  and symlinkTarget (empty unless the entry is a symlink), and round-trips
  through SwiftData.
- [snap] The sidebar's first page is titled "All Apps"; seed rows show the
  app's name and its Kind.
- [self] Seed data contains only apps a scan could find (names, kinds,
  paths in known folders); no starred/to-do sample data remains.
Status: todo

UX:
- Flow: app opens -> sidebar "All Apps" selected -> list of seeded/found apps
- Surface: sidebar page (a place people come back to: a list of apps)
- States: empty "No Apps Found" (see S-003); a row's Kind is a labeled tag,
  never color alone
- Words: "All Apps", Kind labels "npm", "Shell", "Swift"
- Access: sidebar and list are keyboard navigable; VoiceOver reads
  "git, Shell, /opt/homebrew/bin"

### S-002 Scan the known folders
As the user, I press Scan Now and PackageHunter finds the executable apps
in its known folders and lists them.
Screens: all-light.png, all-dark.png
Depends: S-001
Acceptance:
- [unit] In a fixture folder, the scanner (PackageHunterKit, no SwiftUI)
  finds executable files and `.app` bundles, and skips non-executable
  files and plain folders.
- [unit] Entry Type classifies each find: `.app` folder → App Bundle;
  symlink → Symlink; executable text file with a `#!` first line → Script;
  other executable → Binary.
- [unit] Scanning the same folders twice never duplicates an app (same
  path = same app).
- [unit] The folder list comes from fixed known locations relative to the
  home folder — never from the process `PATH` — so a Finder launch (which
  inherits no shell PATH, e.g. no fnm entries) still finds everything.
  System folders (`/usr/bin`, `/bin`, `/usr/sbin`, `/sbin`, `/System`) are
  not in the list.
- [self] Scan Now on a fixture home adds exactly the fixture's apps to the
  store.
- [snap] While scanning, the list area shows "Scanning…" with the count
  found so far, and Scan Now is disabled.
Status: todo

UX:
- Flow: toolbar "Scan Now" (⌘R) -> "Scanning…" appears -> rows appear ->
  "Scanning…" clears; a folder that cannot be read adds one inline line
  under the list, "Couldn't read <folder>", without clearing found apps
- Surface: inline in the list page (the scan acts on what is on screen)
- States: scanning (above); error line per unreadable folder; done =
  rows present, Scan Now enabled again
- Words: button "Scan Now", tooltip "Scan the known folders for apps (⌘R)",
  progress "Scanning… <count> found"
- Access: ⌘R starts the scan; VoiceOver announces "Scanning finished,
  <count> apps found"

### S-003 First launch finds apps on its own
As the user, I open PackageHunter for the first time and it scans by
itself, so I never see an unexplained empty list.
Screens: all-light.png (empty store), all-light.png (after first scan)
Depends: S-002
Acceptance:
- [self] A store with no apps triggers exactly one scan on launch; a
  store that already has apps does not rescan on launch.
- [snap] Before any scan completes, the list shows "No Apps Found" with a
  "Scan Now" button as the first action.
- [manual] Quit and relaunch after a scan: the list is still there and no
  scan starts.
Status: todo

UX:
- Flow: launch -> empty store -> scan starts automatically ->
  "No Apps Found" is replaced by rows (or stays, with the error lines
  from S-002, if every folder failed)
- Surface: inline empty state in the list page (ContentUnavailableView)
- States: empty "No Apps Found — PackageHunter scans the folders where
  npm, shell, and Swift tools install." + "Scan Now" button
- Words: "No Apps Found", "Scan Now"
- Access: the Scan Now button is the first focusable control on the
  empty page

### S-004 Rescan drops apps that are gone
As the user, I press Scan Now after removing a tool, and it disappears
from the list instead of haunting it.
Screens: all-light.png
Depends: S-002
Acceptance:
- [unit] Rescanning a fixture folder after an entry was deleted removes
  that app; after an entry was renamed (same folder), the old name is
  gone and the new name appears.
- [self] Scan (fixture with A) → delete A from fixture → Scan (fixture
  empty) leaves 0 apps from that folder, and apps from other folders
  untouched.
Status: todo

UX:
- Flow: toolbar "Scan Now" (⌘R) -> list rebuilds in place -> vanished
  apps are gone; selection moves to the first remaining row
- Surface: inline in the list page (same action as S-002)
- States: if the rescan finds nothing anywhere, the S-003 empty state
  returns
- Words: "Scan Now" (one verb for both first scan and rescan)
- Access: VoiceOver announces the new count after a rescan

### S-005 npm, Shell, and Swift apps are told apart by Kind
As the user, I can see whether a found command came from npm, from a
shell folder, or from Swift's bin folder.
Screens: all-light.png (rows show Kind labels)
Depends: S-002
Acceptance:
- [unit] A bin symlink whose target resolves into a `node_modules`
  folder is Kind `npm`, and the app's name is the package name from the
  target path.
- [unit] An executable in a scanned bin folder that is neither an npm
  symlink nor in the Swift bin folder is Kind Shell (scripts included).
- [unit] An executable in the Swift bin folder (`~/.swiftpm/bin`) is
  Kind Swift.
- [unit] The known npm locations include the Homebrew prefix
  (`<prefix>/lib/node_modules` + `<prefix>/bin`) and per-version installs
  under fnm (`~/.local/share/fnm/node-versions/*/installation`), found
  by globbing the folder, not by reading npm config or the environment.
- [manual] On this Mac, a scan lists `brew` and `git` as Shell and the
  fnm-provided `node`/`npm` commands as npm.
Status: todo

UX:
- Flow: scan (S-002) -> each row shows its Kind label next to its name
- Surface: inline label in the row; Kind is also the detail field in S-006
- States: a symlink into node_modules whose package folder is missing
  reads "Symlink (broken)" in the detail pane, Kind stays npm
- Words: "npm" (brand spelling, lowercase), "Shell", "Swift"
- Access: VoiceOver reads name and Kind for every row; Kind never rests
  on color alone

### S-006 Inspect the selected app
As the user, I select an app and see exactly where it lives and what it
is, while I keep browsing the list.
Screens: all-light.png, all-dark.png (detail column)
Depends: S-001
Acceptance:
- [snap] Selecting a row shows, in the detail column: Name, Kind, Path,
  Source Folder, Entry Type — and, for a symlink, its target path.
- [snap] With nothing selected, the detail column shows "No Selection".
- [snap] A long path truncates in the field with the full path in its
  tooltip.
Status: todo

UX:
- Flow: click/arrow to a row -> detail updates in the right-hand column
  -> arrow keys keep moving through rows without leaving the list
- Surface: detail column of the split view (shows details of the
  selection while people keep working)
- States: no selection "No Selection"; broken symlink adds the inline
  note "Symlink target is missing"
- Words: field labels "Kind", "Path", "Source Folder", "Entry Type",
  "Symlink Target"
- Access: every field is readable by VoiceOver in order; selection
  follows focus in the list

### S-007 Results survive a restart
As the user, I quit PackageHunter and reopen it, and my last scan is
still on screen.
Screens: all-light.png
Depends: S-002
Acceptance:
- [self] After a fixture scan, reopening the same store shows the same
  app count with no scan run.
- [manual] Quit and relaunch the installed app: yesterday's list is
  intact and no scan overwrites it.
Status: todo

UX:
- Flow: launch -> stored list shown as-is -> Scan Now (⌘R) only when asked
- Surface: none new (the S-003 page, populated)
- States: none new
- Words: none new
- Access: none new

## M2 — Organize

### S-009 Search by name
As the user, I type part of a name and the list narrows to matches.
Screens: all-light.png (search field, filtered list)
Depends: S-006
Acceptance:
- [snap] Typing in the search field (⌘F) filters rows by name as I type;
  clearing it restores the full list.
- [snap] A search with no matches shows "No Apps Match “<text>”" and a
  "Clear Search" button.
- [self] Search matches substrings case-insensitively.
Status: todo

### S-010 One sidebar page per Kind
As the user, I open the npm page and see only npm apps.
Screens: npm-light.png, shell-light.png, swift-light.png
Depends: S-005
Acceptance:
- [snap] Sidebar pages "All Apps", "npm", "Shell", "Swift" each list only
  their Kind (All Apps = everything).
- [snap] An empty Kind page shows "No <Kind> Apps Found" with "Scan Now".
- [self] Page counts equal the per-Kind counts in the store.
- [self] Filtering by Source Folder (from the detail pane) lists exactly
  that folder's apps.
Status: todo

### S-011 Favorite an app
As the user, I star an app to pin it on the Favorites page.
Screens: all-light.png (starred row), favorites-light.png
Depends: S-001
Acceptance:
- [snap] The star button on a row and in the detail pane toggles the
  star; the Favorites sidebar page lists exactly the starred apps.
- [self] Starring, rescanning (the app still exists), and unstarring all
  behave; a rescan keeps the star on apps that remain.
Status: todo

### S-012 Sort the list
As the user, I sort apps by name or by Kind so related tools sit together.
Screens: all-light.png
Depends: S-010
Acceptance:
- [snap] The sort menu (Name, Kind) reorders rows within a second, in
  light and dark.
- [self] Sorting is stable and survives a restart via the stored choice.
Status: todo

## M3 — Act on an app

### S-013 Reveal in Finder
As the user, I can open a Finder window showing the selected app's file.
Screens: all-light.png (detail pane, Reveal button)
Depends: S-006
Acceptance:
- [manual] The detail pane's "Reveal in Finder" button and the row's
  context-menu item open Finder with the app's path selected.
- [self] The command is disabled with no selection.
Status: todo

### S-014 Copy Path
As the user, I can copy the selected app's full path to paste into a
terminal.
Screens: all-light.png (detail pane, Copy Path button)
Depends: S-006
Acceptance:
- [self] Copy Path puts the exact path string on the pasteboard.
- [snap] The button has tooltip "Copy the app's path (⌥⌘C)".
Status: todo

## Later

- S-020 Include `/Applications` and `~/Applications` app bundles on their
  own "Apps" page, kept apart from found commands.
- S-021 Show an npm app's version (from its `package.json`) and a Swift
  binary's folder date.
- S-022 Menu-bar quick search panel with a global shortcut.
- S-023 CLI: `packagehunter list/search/path` for scripts and agents.
- S-024 Open-source release: final name and bundle ID, notarized DMG,
  README with screenshots.
- S-025 Scan folders the user adds in Settings (one tab, like the
  template's General tab).

## Dropped

- Installing, uninstalling, or updating packages — PackageHunter only finds.
- Editing PATH, shell config, or npm config.
- Accounts, sharing, teams, sync, iCloud.
- Telemetry and analytics.
- Windows and Linux builds.
- Running a found command from inside PackageHunter.
