# PackageHunter stories

From `docs/BRIEF.md`. Terms follow `docs/GLOSSARY.md`. Snapshot pages are
the sidebar page ids the template's snapshot mode captures (`all`, …).

Brief coverage: job 1 (scan) → S-002–S-005, S-007 · job 2 (search/filter)
→ S-009, S-010 · job 3 (understand: size, version, location, dependency
tree, used by) → S-001, S-006, S-015–S-017, S-020 · job 4 (check for
updates) → S-018 · job 5 (maintain npm) → S-019, S-021.

Decisions behind M3–M4: npm is the first managed ecosystem (other Kinds
are discover-only); removal always confirms with the exact files listed;
updating runs the manager (`npm`) from inside the app; dependencies are
the full transitive tree as installed.

## M1 — Core loop: discover and understand one app

### S-001 Rename Item to DiscoveredApp
As the user, I see "All Apps" instead of the template's "All Items", and
each row is a found app, not a to-do.
Screens: all-light.png, all-dark.png (seeded)
Acceptance:
- [unit] DiscoveredApp stores name, kind, path, sourceFolder, entryType,
  symlinkTarget (empty unless the entry is a symlink), version ("—" when
  unknown), and sizeBytes, and round-trips through SwiftData.
- [snap] The sidebar's first page is titled "All Apps"; seed rows show the
  app's name and its Kind.
- [self] Seed data contains only apps a scan could find (names, kinds,
  paths in known folders, plausible versions and sizes); no starred/to-do
  sample data remains.
Status: done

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
Status: done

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
Status: done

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
Status: done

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
- [manual] On this Mac, a scan lists `brew` as Shell and the
  fnm-provided `node`/`npm`/`corepack` commands (node Shell, the rest
  npm). `git` here is `/usr/bin/git`, a system folder the scanner
  deliberately excludes, so it correctly does not appear.
Status: done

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
  Source Folder, Entry Type, Version, and Size on Disk — and, for a
  symlink, its target path.
- [snap] With nothing selected, the detail column shows "No Selection".
- [snap] A long path truncates in the field with the full path in its
  tooltip.
Status: done

UX:
- Flow: click/arrow to a row -> detail updates in the right-hand column
  -> arrow keys keep moving through rows without leaving the list
- Surface: detail column of the split view (shows details of the
  selection while people keep working)
- States: no selection "No Selection"; broken symlink adds the inline
  note "Symlink target is missing"
- Words: field labels "Kind", "Path", "Source Folder", "Entry Type",
  "Version", "Size on Disk", "Symlink Target"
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
Status: done

UX:
- Flow: launch -> stored list shown as-is -> Scan Now (⌘R) only when asked
- Surface: none new (the S-003 page, populated)
- States: none new
- Words: none new
- Access: none new

### S-015 Measure the size on disk
As the user, I see how much disk each app holds, so the big ones are
easy to spot.
Screens: all-light.png (detail column, Size on Disk)
Depends: S-002
Acceptance:
- [unit] For a fixture package folder with files of known sizes, Size on
  Disk is their sum; an `.app` bundle sums recursively.
- [unit] A symlink inside the folder pointing outside it does not add
  the target's size (no double-counting across apps), and a symlink loop
  in the fixture terminates.
- [unit] A single-file binary or script reports its own file size.
- [snap] Size on Disk reads in human units ("412 MB", "18 KB"), and an
  unreadable folder in the tree shows the size of what could be read.
Status: done

UX:
- Flow: scan (S-002) -> Size on Disk filled per app -> visible in the
  detail pane (S-006) and announced by VoiceOver
- Surface: inline field in the detail column (S-006)
- States: size 0/unreadable shows "—" with tooltip "Size couldn't be read"
- Words: "Size on Disk", values like "412 MB" (system byte formatting)
- Access: VoiceOver reads "Size on Disk, 412 megabytes"

### S-016 Read the current version
As the user, I see each app's installed version when it carries one.
Screens: all-light.png (detail column, Version)
Depends: S-002
Acceptance:
- [unit] An npm fixture's Version is the `version` field of its
  `package.json`, never anything derived from the bin link name.
- [unit] A Shell script and a bare Swift binary report Version "—";
  a script whose first lines name a version in a comment still reports
  "—" (no guessing in v1).
- [snap] The detail pane shows the Version for an npm app and "—" for a
  shell app.
Status: done

UX:
- Flow: scan (S-002) -> Version filled where known -> detail pane (S-006)
- Surface: inline field in the detail column (S-006)
- States: unknown = "—" (same in every row, never blank)
- Words: "Version"
- Access: VoiceOver reads "Version, 2.1.0" or "Version, unknown"

### S-017 Show the full dependency tree
As the user, I unfold an app's dependency tree — everything it needs,
transitively, with versions — and see what it needs to run.
Screens: all-light.png (detail column, dependency tree)
Depends: S-016
Acceptance:
- [unit] For an npm fixture `a → b → c` installed in nested
  `node_modules`, the tree for `a` is a, then b, then c, each with its
  installed version.
- [unit] A dependency declared in `package.json` but absent from
  `node_modules` appears in the tree marked "Not installed".
- [unit] The same package nested twice shows both places (no dedup
  across branches); a dependency cycle in the fixture terminates and
  marks the repeat.
- [unit] A Shell script's detail shows one runtime line — its shebang
  interpreter (for example `Needs: python3` from `#!/usr/bin/env python3`)
  — and no tree. An npm app shows its `engines` requirement (for example
  `Needs: node >=18`) when the field exists.
- [snap] The tree indents by depth, expands/collapses per branch, and a
  deep fixture tree stays readable in light and dark.
Status: done

UX:
- Flow: select an app (S-006) -> "Dependencies" section in the detail
  column -> disclosure triangles unfold each branch; missing entries
  read "name — Not installed"
- Surface: section inside the detail column (details of the selection,
  S-006's surface); the tree is a nested list, not a popover or sheet
- States: no dependencies = "No dependencies"; script = the single
  "Needs:" line; unreadable package.json = "Couldn't read dependencies"
  inline, rest of the detail intact
- Words: section "Dependencies", runtime line "Needs: node >=18",
  "Not installed"
- Access: tree is keyboard navigable; VoiceOver reads depth ("level 2,
  c, version 1.0.0")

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
UX:
- Flow: ⌘F or click Search -> type -> list narrows per character ->
  clear (✕ in field) -> full list returns
- Surface: inline search field bound to the list (input people repeat
  while they watch the result)
- States: no matches "No Apps Match “<text>”" with "Clear Search"
  button; empty text = the page's normal list
- Words: prompt "Search", "No Apps Match", button "Clear Search"
- Access: ⌘F focuses the field; Escape clears and returns focus to
  the list; VoiceOver reads the match count
Status: done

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
UX:
- Flow: sidebar Kind page -> only that Kind lists; detail pane Source
  Folder value is a button -> chip above the list shows the folder ->
  "Clear" removes the filter
- Surface: sidebar pages (collections people return to); the Source
  Folder filter appears inline as a chip row in the list
- States: empty Kind page "No <Kind> Apps Found" + "Scan Now"; filter
  chip reads the folder path with a "Clear" button beside it
- Words: pages "All Apps", "npm", "Shell", "Swift"; button "Clear",
  tooltip "Show only apps from this folder"
- Access: pages are sidebar rows (arrow keys); the chip's Clear is a
  real button with the folder in its VoiceOver label
Status: done

### S-011 Favorite an app
As the user, I star an app to pin it on the Favorites page.
Screens: all-light.png (starred row), favorites-light.png
Depends: S-001
Acceptance:
- [snap] The star button on a row and in the detail pane toggles the
  star; the Favorites sidebar page lists exactly the starred apps.
- [self] Starring, rescanning (the app still exists), and unstarring all
  behave; a rescan keeps the star on apps that remain.
UX:
- Flow: star button on the row, or "Add to Favorites" in the detail
  pane -> star fills -> app appears on the Favorites page; same
  buttons again remove it
- Surface: inline buttons on the row and in the detail column (S-006)
- States: starred shows filled star in row and detail, whatever page
  is open; Favorites page empty reads "No Favorites" +
  "Star an app to pin it here."
- Words: tooltips "Add to Favorites" / "Remove from Favorites",
  page "Favorites"
- Access: star buttons carry full labels (not just the glyph);
  VoiceOver reads "typescript, npm, Favorite" state
Status: done

### S-012 Sort the list
As the user, I sort apps by name, Kind, or Size on Disk so the biggest
or related tools sit together.
Screens: all-light.png
Depends: S-010, S-015
Acceptance:
- [snap] The sort menu (Name, Kind, Size) reorders rows within a second,
  in light and dark.
- [self] Sorting is stable and survives a restart via the stored choice.
UX:
- Flow: toolbar Sort menu -> Name / Kind / Size -> list reorders at
  once and stays that way next launch
- Surface: inline menu in the toolbar (changes one value, the order,
  on screen)
- States: a checkmark sits beside the current order; Size is
  largest-first so disk hogs lead
- Words: menu "Sort", items "Name", "Kind", "Size", tooltip
  "Sort apps"
- Access: menu is fully keyboard operable; VoiceOver announces the
  new order ("Sorted by size, largest first")
Status: done

### S-013 Reveal in Finder
As the user, I can open a Finder window showing the selected app's file.
Screens: all-light.png (detail pane, Reveal button)
Depends: S-006
Acceptance:
- [manual] The detail pane's "Reveal in Finder" button and the row's
  context-menu item open Finder with the app's path selected.
- [self] The command is disabled with no selection.
UX:
- Flow: detail pane "Reveal in Finder", or row context menu ->
  Finder window opens with the app's file selected -> back in
  PackageHunter the selection is unchanged
- Surface: button in the detail column's Actions section (acts on
  the selection, S-006); same item in the row's context menu
- States: with no selection the detail pane is S-006's "No Selection"
  (no button exists to press); a broken symlink still reveals its
  bin folder, where the dead link sits
- Words: "Reveal in Finder", tooltip "Show the app's file in Finder"
- Access: button is in the detail tab order; context-menu item is
  the same action, keyboard reachable via the row
Status: done

### S-014 Copy Path
As the user, I can copy the selected app's full path to paste into a
terminal.
Screens: all-light.png (detail pane, Copy Path button)
Depends: S-006
Acceptance:
- [self] Copy Path puts the exact path string on the pasteboard.
- [snap] The button has tooltip "Copy the app's path (⌥⌘C)".
UX:
- Flow: detail pane "Copy Path" (⌥⌘C), or row context menu -> path
  lands on the clipboard -> paste into any terminal
- Surface: button in the detail column's Actions section beside
  Reveal in Finder; same item in the row's context menu
- States: pressed = clipboard holds the exact Path field text;
  no selection = no button (S-006 empty state)
- Words: "Copy Path", tooltip "Copy the app's path (⌥⌘C)"
- Access: ⌥⌘C copies the selection from anywhere in the window;
  VoiceOver announces "Path copied" 
Status: done

## M3 — Check for updates

### S-018 Check for the latest version
As the user, I press Check for Updates and learn which apps have a newer
version out there, without leaving PackageHunter.
Screens: all-light.png (Update Available label), all-dark.png
Depends: S-016
Acceptance:
- [unit] Given a recorded registry response (fixture JSON, no live
  network in tests), an npm app's Latest Version is the registry's
  newest stable version, and "2.0.0" installed vs "2.1.0" latest marks
  it Update Available.
- [unit] Installed equal to latest, latest older, or a prerelease-only
  response never marks Update Available; Shell/Swift apps are skipped
  (no registry to ask) and stay unmarked.
- [snap] The detail pane shows Latest Version only after a check;
  beforehand it reads "Not checked". An Update Available app shows the
  label in its row and detail.
- [snap] With no network, the check ends with one inline line "Couldn't
  check for updates" and the list unchanged.
- [manual] On this Mac, Check for Updates fills Latest Version for the
  fnm npm globals, and a second press within the hour reuses the cached
  answer.
Status: done

UX:
- Flow: toolbar/menu "Check for Updates" -> progress words
  "Checking… <done> of <count>" -> labels appear per row; per-app button
  in the detail pane checks just the selection
- Surface: inline in the list and detail (results live where the app is)
- States: not checked "Not checked"; checking (count words + Cancel);
  failure = the one inline line above; up to date = no label
- Words: "Check for Updates", "Latest Version", "Update Available",
  "Not checked", "Couldn't check for updates"
- Access: VoiceOver announces "3 updates available" at the end; the
  label is text, never color alone

## M4 — Maintain npm packages

Test package (agreed 2026-12-14): `uuid@8.3.2` installed globally in the
fnm prefix as the sacrificial subject for S-019 (update to the latest
14.0.3) and S-021 (complete removal). Zero dependencies, not Core, so
update/remove tests on it cannot break other globals; reinstalling it
is `npm install -g uuid@8.3.2`.

### S-019 Update one package in one click
As the user, I press Update on an npm app with a newer version and
PackageHunter updates it for me.
Screens: all-light.png (detail pane, Update button and progress)
Depends: S-018
Acceptance:
- [unit] The command built for a fixture app is the manager update for
  exactly that package (`npm install -g <name>@latest` — the reliable
  route to dist-tags.latest across majors; `npm update -g` respects
  the installed range), and no other package is named in it.
- [self] Against a fake manager runner, Update reports success, the
  app's Version becomes the fixture's new version after the rescan, and
  a failing runner shows the failure inline with the manager's last
  output lines — the row and its old version stay.
- [snap] While updating, the detail pane shows "Updating <name>…" with
  Cancel; the button reads "Update to <Latest Version>".
- [manual] On this Mac, updating one real npm global brings its Version
  to the Latest Version shown by S-018.
- [self] A Core app (foundation tool per `CoreClassifier`, e.g. npm
  itself) can be updated like any npm app; Core only ever blocks
  removal (S-021).
- [snap] The Update button exists only when an update is available
  ("Update to <Latest Version>"); a checked-and-current app shows a
  disabled "Up to Date" instead, and an unchecked app shows no button.
  Pressing it opens a confirmation naming the exact command that will
  run ("Update <name> to <Latest Version>?", "Update Package"/"Cancel")
  before anything executes.
- [self] Requesting an update only arms the confirmation; non-npm and
  up-to-date apps cannot arm it. A checked latest version survives
  rescans, including the rescan right after a successful update.
Status: done

UX:
- Flow: detail pane "Update to 2.1.0" -> progress in the detail pane ->
  success: Version changes in place, "Update Available" label clears;
  failure: inline error with output, old version intact
- Surface: inline in the detail column (acts on the selection, S-006)
- States: updating (above, Cancel safe); failed = error lines kept on
  screen until the next action; non-npm apps show the button disabled
  with tooltip "Only npm apps can be updated here"
- Words: "Update to <version>", "Updating <name>…", "Couldn't update
  <name>"
- Access: ⌘U updates the selection; VoiceOver announces success/failure

### S-020 See what depends on a package
As the user, I see which found apps need a package before I touch it.
Screens: all-light.png (detail column, Used By)
Depends: S-017
Acceptance:
- [unit] In a fixture where `a` and `b` both depend (transitively) on
  `c`, c's Used By lists a and b; an app nothing depends on reads
  "Nothing else found depends on this".
- [snap] The detail pane's "Used By" section lists each dependent app
  with its Kind; choosing one selects that app in the list.
Status: done

UX:
- Flow: select an app -> "Used By" section under Dependencies -> click
  a dependent -> list selection moves to it
- Surface: section inside the detail column (S-017's surface)
- States: empty "Nothing else found depends on this"
- Words: "Used By"
- Access: dependent rows are buttons with the app name as their label

### S-021 Remove a package completely
As the user, I remove an npm package in one click and everything it
owns — package folder and bin links — is gone, after I see the list.
Screens: all-light.png (detail pane, confirmation dialog)
Depends: S-020
Acceptance:
- [unit] The confirmation's file list for a fixture npm app is exactly:
  its package folder in the global `node_modules` and each of its bin
  symlinks — never shared caches (`~/.npm`), other packages, or the
  user's config files.
- [unit] The command built is the manager removal for exactly that
  package (`npm uninstall -g <name>` semantics); the file list is what
  the scanner (S-002/S-005) found, shown before anything runs.
- [self] With no dependents, confirming against a fake manager runner
  removes the row after rescan; cancelling removes nothing. With
  dependents (S-020), the dialog names them above the file list.
- [snap] The dialog is titled "Remove <name>?", lists the files and any
  dependents, and its buttons are "Remove Package" and "Cancel".
- [manual] On this Mac, removing one throwaway npm global leaves neither
  its folder nor its bin link, and the next scan shows no trace.
- [self] A Core app (brew, node, npm, git, shells, python… per
  `CoreClassifier`) is never offered removal: `canRemove` is false, the
  detail pane shows the Core note instead of a Remove button, and the
  confirmation flow cannot be reached for it.
Status: done

UX:
- Flow: detail pane "Remove…" (⌥⌘Delete) -> confirmation dialog listing
  files (+ dependents warning) -> "Remove Package" runs the manager ->
  progress -> row gone after rescan; "Cancel"/Escape removes nothing
- Surface: confirmation dialog (a rare action that destroys data and
  cannot be undone — the one modal this milestone opens)
- States: dialog with dependents puts "Also used by: <names>" first;
  failure keeps the dialog's error inline and removes nothing
- Words: "Remove…", title "Remove <name>?", "Remove Package", "Cancel",
  never "Yes"/"No"
- Access: Escape cancels; the file list is VoiceOver-readable before
  confirming; non-npm apps show Remove disabled ("Only npm apps can be
  removed here")

## M5 — Homebrew

Test subject (agreed and installed 2026-12-14): `hello` 2.12.3 via
`brew install hello` — one binary, no dependents, reinstallable in
seconds; the sacrificial formula for S-031's manual update/remove
steps.

### S-030 Recognize Homebrew apps
As the user, I see Homebrew formulae as their own Kind with their real
version and full on-disk size, instead of anonymous shell links.
Screens: brew-light.png, all-light.png (seeded git row)
Depends: S-011 (pages), S-015, S-016
Acceptance:
- [unit] A bin symlink into `<prefix>/Cellar/<formula>/<version>/…`
  classifies Kind Homebrew, with Version = the Cellar version segment
  and the formula identifier = the Cellar segment (e.g. `openssl@4`),
  even when the bin name differs (alias links share one formula).
- [unit] Size on Disk for a Homebrew app is the whole
  Cellar/<formula>/<version> directory, symlink-safe as in S-015.
- [unit] The `brew` binary itself (target outside Cellar) stays Kind
  Shell and Core; a personal script in a scanned folder is unaffected.
- [self] Stored Shell rows whose targets enter a Cellar are
  reclassified Homebrew on launch (kind, formula, version refreshed
  from stored fields), without a rescan.
- [snap] The sidebar gains a "Homebrew" page listing only Homebrew
  apps; rows read "Homebrew" as their Kind and the detail Version
  shows the Cellar version.
Status: done

UX:
- Flow: scan or launch -> Homebrew rows carry the Homebrew Kind ->
  sidebar Homebrew page filters them
- Surface: Kind label in rows/detail (S-006); one more sidebar page
  (S-010's pattern)
- States: version-less Cellar entries (unpacked layout oddities) read
  Version "—", Kind stays Homebrew
- Words: Kind label "Homebrew", page "Homebrew"
- Access: VoiceOver reads "openssl, Homebrew, version 4.1.1"

### S-031 Update and remove Homebrew apps
As the user, I update and remove Homebrew formulae from the detail
pane with the same confirmations as npm, and PackageHunter runs
`brew` itself.
Screens: all-light.png (detail Actions for a Homebrew app)
Depends: S-030, S-019, S-021
Acceptance:
- [unit] Commands built for a fixture formula are exactly
  `brew upgrade <formula>` and `brew uninstall <formula>`, run with
  the brew executable resolved from the app's own prefix (sibling of
  its bin folder, then fixed prefixes) — never PATH.
- [unit] `brew uses --installed <formula>` output parses to the
  dependent formula names list shown in the removal confirmation.
- [self] Against a fake runner, update and removal record exactly
  those commands; a Core formula (openssl) has an empty removal plan
  and no reachable remove action, while `brew` itself stays Core.
- [snap] The update confirmation names the exact brew command;
  the removal confirmation lists the Cellar formula directory and
  every bin link the scanner found for that formula, plus "Also
  used by:" names when `brew uses` reports any.
- [manual] With the agreed test formula installed: Update runs the
  shown command and the app rescans; Remove… shows the exact files,
  confirming removes the formula and its bin link, and the next scan
  shows no trace.
Status: done

UX:
- Flow: detail Actions "Update"/"Remove…" -> confirmation naming the
  exact brew command (and files, for removal) -> progress with Cancel
  -> rescan; Escape/Cancel changes nothing
- Surface: confirmation dialogs in the detail column (S-019/S-021
  patterns); before the removal dialog, `brew uses` runs behind the
  button's spinner so the warning is current
- States: Core formulae show the Core note and no Remove button;
  updating shows "Updating <name>…"; failure shows the inline error
  with brew's last output lines, formula untouched
- Words: "Update", "Update Package", "Remove…", "Remove Package",
  "Also used by:"
- Access: dialogs are VoiceOver-readable before confirming; Escape
  cancels both

## M6 — Update All

### S-033 Update all pending npm packages in one run
As the user, I press Update All and every npm app with a newer version
updates in one confirmed run, instead of one dialog per package.
Screens: all-light.png (toolbar count, confirmation dialog)
Depends: S-018, S-019
Acceptance:
- [self] The pending list is exactly the found npm apps whose checked
  latest version is newer (Core npm apps included — they may update),
  sorted by name; Homebrew apps are not in this run.
- [self] Against a fake runner, confirming runs one
  `install -g <pkg>@latest` per pending package, sequentially; one
  failure is recorded for that package and does not stop the rest.
- [snap] The toolbar button reads "Update All" disabled when nothing
  is pending and "Update All (N)" otherwise; the confirmation lists
  each "name old → new" and the exact command pattern before anything
  runs ("Update All"/"Cancel").
- [snap] While running, the list header shows "Updating… <done> of
  <total>" with Cancel; cancelling stops between packages.
- [manual] On this Mac: Check for Updates, then Update All — the
  dialog lists the pending packages, confirming updates each, and the
  rescan afterwards shows them current.
Status: done

UX:
- Flow: toolbar "Update All (N)" -> one confirmation listing every
  package old → new -> sequential progress in the list header ->
  rescan; Cancel stops between packages, finished ones stay updated
- Surface: toolbar button + confirmation dialog over the list (the
  S-019/S-021 dialog pattern, one dialog for the batch)
- States: none pending = disabled button with help "No updates
  available — press Check for Updates first"; a failed package keeps
  its inline failure in its detail pane (S-019) while the rest finish
- Words: "Update All (N)", dialog "Update N packages?", buttons
  "Update All" / "Cancel", progress "Updating… <done> of <total>"
- Access: the dialog lists every package for VoiceOver before
  confirming; Escape cancels without running anything

## M7 — Health

### S-035 Health findings: broken links, shadowing, unlinked packages
As the user, I open Health and see what is wrong with my installs —
dead links, commands shadowed by duplicates, and packages installed
with no command in PATH — instead of discovering it by accident.
Screens: health-light.png, health-dark.png (seeded findings)
Depends: S-002, S-010
Acceptance:
- [unit] Broken links are exactly the symlink apps whose target does
  not exist (including npm bin links into deleted package folders).
- [unit] Shadowed commands group apps by name across distinct paths;
  a name found once is never a finding.
- [unit] Installed-but-no-command lists Cellar formula directories
  and global `node_modules` package directories that no discovered app
  maps to (e.g. a library formula with no bin link).
- [self] In the app: a fixture broken link, a duplicated name, and an
  unlinked Cellar path each surface in the matching finding; removing
  the fixture rows clears them.
- [snap] The Health page groups findings under "Broken Links",
  "Shadowed Commands", and "Installed, No Command" headers with
  counts; an empty result shows "No Health Findings". Choosing a
  broken/shadowed row selects that app; an unlinked row offers
  Reveal in Finder for its folder.
Status: done

UX:
- Flow: sidebar Health -> grouped findings -> choose a row -> app
  selected in the list (or its folder revealed for unlinked) ->
  detail pane shows the usual actions, including Remove for broken
  npm links
- Surface: sidebar page (a place people return to after installs and
  removals); findings are grouped sections inside the list column
- States: empty "No Health Findings" with "Your links are healthy."
  and a Scan Now button; sections with no findings are omitted
- Words: page "Health", headers "Broken Links", "Shadowed Commands",
  "Installed, No Command"
- Access: headers are section titles in VoiceOver order; every row is
  a button or a selectable row with the app/path in its label

## M8 — Applications

### S-036 Include /Applications apps on their own page
As the user, I see every `.app` bundle in `/Applications` and
`~/Applications` on an Apps page — kept apart from the found commands
in All Apps — with its version and true bulk on disk.
Screens: apps-light.png, apps-dark.png (seeded Safari)
Depends: S-010, S-015, S-016
Acceptance:
- [unit] A `.app` bundle (or a symlink to one) in an Applications
  folder classifies Kind App, Entry Type App Bundle, with Version
  from its `Info.plist` (`CFBundleShortVersionString`, falling back
  to `CFBundleVersion`) and Size on Disk from the whole bundle.
- [unit] Apple system locations (`/System/Applications`,
  `/System/Library/CoreServices`) are not scanned, mirroring the
  system-bin exclusion in S-002.
- [self] The Apps page lists only Kind App, and All Apps excludes it;
  search and sorting apply within the page as elsewhere.
- [snap] Sidebar gains "Apps"; rows read Kind "App" with version in
  the detail pane; an empty Apps page reads "No Apps Found".
Status: done

UX:
- Flow: sidebar Apps -> bundles list -> select one -> detail with
  version/size; Reveal/Copy/Favorite work as elsewhere; no Update or
  Remove is offered for App kind in this milestone
- Surface: sidebar page (S-010's pattern), Kind label "App"
- States: empty "No Apps Found" + Scan Now (same words as All Apps,
  computed from the page, not duplicated per kind)
- Words: page "Apps", Kind "App"
- Access: VoiceOver reads "Safari, App, version 18.0"

## M9 — Swift Packages

### S-034 Discover and manage Swift source packages
As the user, I see my Swift package checkouts — projects and
dependencies sitting in Developer folders and Xcode's DerivedData —
with their size, version, and declared dependencies, and I can update
them with `git pull` or remove the folder after confirmation.
Screens: swiftpackages-light.png (seeded package)
Depends: S-002, S-010, S-015, S-016, S-017, S-020, S-021
Acceptance:
- [unit] Scanner finds package directories (containing
  `Package.swift`) at depth 1–2 under known roots (`~/Developer`,
  `~/development`, `~/Projects`, `~/projects`) and in
  `DerivedData/*/SourcePackages/checkouts/*`; nested packages inside
  a found package and deeper nests are not reported.
- [unit] Dependencies are the direct `.package(...)` declarations
  parsed from the manifest text (by `name:` or from the `url:` last
  component, `.git` stripped), de-duplicated.
- [unit] Version is the exact git tag at HEAD when present, else the
  short commit hash; a non-git folder reads "—" and offers no update.
- [self] Updating a fixture package runs `git -C <dir> pull --ff-only`
  through the fake runner; removing one deletes exactly its folder
  after confirmation and the row drops on rescan.
- [snap] A "Swift Packages" sidebar page lists Kind "Swift Package"
  rows kept out of All Apps; detail shows Version, Size on Disk, and
  direct dependencies, with Update (git repos only) and Remove…
  actions like the other managers.
Status: done

UX:
- Flow: scan -> Swift Packages page -> select a package -> detail
  shows version/size/direct dependencies -> Update (confirmation
  naming the git command) or Remove… (confirmation naming the folder)
- Surface: sidebar page (S-010 pattern); dialogs in the detail pane
  (S-019/S-021 patterns)
- States: no git repo = no Update button (folder delete still
  offered after confirmation); dirty working tree is git's own
  refusal, shown inline from git's output
- Words: page "Swift Packages", Kind "Swift Package", Entry Type
  "Package Folder"
- Access: VoiceOver reads "swift-argument-parser, Swift Package,
  version 1.7.0"

## M10 — Custom Folders

### S-039 Custom scan folders in Settings
As the user, I add my own folders in Settings and PackageHunter scans
them too — for commands in them and for Swift packages under them —
so installs outside the built-in locations still show up.
Screens: settings-folders-light.png, settings-folders-dark.png
Depends: S-002, S-034
Acceptance:
- [unit] Custom folders join the known list as both bin folders and
  package roots; a custom folder that duplicates a built-in path
  never duplicates findings (path dedupe as in S-002).
- [self] Adding a folder persists it (survives relaunch), adding the
  same path twice keeps one entry, and removing it stops future scans
  from using it; test and snapshot runs never write the real list.
- [snap] Settings gains a "Folders" tab listing each custom folder
  with a remove button and an "Add Folder…" picker; with none added
  it reads "No custom folders." and explains what they are for.
- [manual] Add a folder holding a script, rescan, and the script
  appears in All Apps; remove the folder, rescan, and it is gone.
Status: done

UX:
- Flow: Settings (⌘,) -> Folders tab -> "Add Folder…" -> choose a
  folder in the picker -> row appears -> next Scan Now includes it;
  trash button on a row removes it from the list (nothing on disk is
  touched)
- Surface: Settings tab with one grouped Form (S-011's Settings
  pattern); the folder picker is the system open panel
- States: empty "No custom folders." plus one explanatory line;
  rows truncate long paths in the middle with the full path in a
  tooltip
- Words: tab "Folders", button "Add Folder…", remove tooltip
  "Remove folder from the list", help line "PackageHunter also
  scans these folders for commands and Swift packages."
- Access: every row's remove button carries a full label including
  the path; the list is keyboard navigable in the Settings window

## M11 — Menu Bar Quick Search

### S-037 Quick search from the menu bar, anywhere
As the user, I press ⌥⌘F in any app, type a name, and jump straight
to that app in PackageHunter — without first switching to it.
Screens: panel (manual visual check; panels are not in snapshot mode)
Depends: S-009
Acceptance:
- [unit] Ranking puts name prefix matches first, then name contains,
  then path contains; favorites lead within a tier; at most 8
  results; an empty query suggests favorites first.
- [self] Opening a result selects it and switches the sidebar to its
  Kind page (npm → npm, bundle → Apps, package → Swift Packages).
- [snap] The main window gains no changes except a "Quick Search"
  menu item and a Settings toggle; the panel itself is verified
  manually below.
- [manual] From another app (e.g. Finder or a terminal): ⌥⌘F opens
  the panel under the menu bar with the search field focused;
  typing filters live, ↑/↓ move, Return opens the app selected in
  the main window and brings it front, Escape and clicking away
  dismiss. The menu-bar item toggles the panel by click too, and
  Settings → General → "Show in menu bar" hides it entirely.
Status: done

UX:
- Flow: ⌥⌘F (Carbon hotkey, no permission) or menu-bar click ->
  panel opens under the menu bar, field focused -> type -> ↑/↓ +
  Return (or click) -> main window front with the app selected ->
  panel closes; Escape/click-away dismisses without opening anything
- Surface: nonactivating floating panel (Spotlight-style: the other
  app stays front until you open a result); one modal-free surface,
  never over the main window's own dialogs
- States: empty query shows favorites first; no matches reads
  "No results for “<text>”"; results cap at 8 rows
- Words: field prompt "Search apps and packages", footer "Open
  PackageHunter", "Quit PackageHunter"; Settings toggle "Show in
  menu bar"
- Access: the whole flow is keyboard-only (focus starts in the
  field, arrows move, Return opens, Escape closes); VoiceOver reads
  result name, Kind, and path

## M12 — Agent CLI

### S-038 `packagehunter` command line for scripts and agents
As a script (or an agent), I run `packagehunter` in a terminal to
list, search, and locate discovered packages, and steer the window —
against the running app, over its private socket, never the database
file.
Screens: none (terminal); help text is the interface
Depends: S-009, S-017
Acceptance:
- [self] `status`, `packages list`, `packages search`, `packages
  show`, and `packages path` read through the running app in JSON
  and plain forms; lists honor `--limit`/`--offset` with `total` and
  `nextOffset`; `path` prints the bare path for shell substitution.
- [self] `open <page|id>` switches the window page/selects the app
  live; unknown ids and ambiguous names fail with `not_found`/
  `usage` and the next command to run; `--no-launch` against a
  stopped app exits 4 (`app_unavailable`).
- [snap] `check-agent-cli.sh` passes against a test copy (help,
  JSON output, error codes, read commands, MCP tool list); the main
  window snapshots are unchanged.
- [manual] From a terminal with the app closed, `packagehunter
  list --json` starts the app in the background and answers; with
  the app open, `packagehunter search uuid` finds the test package.
Status: done

UX:
- Flow: `packagehunter <command>` -> socket -> running app (started
  in the background when closed) -> one line back; `open` changes
  the visible window at once
- Surface: terminal only; commands are `<noun> <verb>`
  (`packages list`) with top-level `list`/`search`/`path` aliases
- States: app not running and `--no-launch` = exit 4 with the fix in
  the message; ambiguous name = usage error naming the count
- Words: ids are the first 8 uuid characters (any unique prefix
  works); errors follow rules.md exit codes 0/1/2/3/4
- Access: `help` and `help <command>` teach every command with
  params and a runnable example; `--json` everywhere for scripts

## M13 — Improvements

### S-041 A one-paragraph summary of what each app does
As a non-technical user (or a developer new to a package), I open an
app and immediately read what it is for, in the publisher's own words,
without opening its folder or website.
Screens: all-light.png (Summary section in the detail pane)
Depends: S-006, S-031 (brew info fetch pattern)
Acceptance:
- [unit] npm apps take their summary from `package.json`
  `description`, falling back to the package README's first
  meaningful paragraph (HTML, badges, and headings skipped).
- [unit] Swift packages take the README's first meaningful
  paragraph; shell scripts take their leading header comments when
  present; GUI apps and plain binaries show nothing.
- [unit] `brew info` JSON parses to the formula's one-line desc.
- [self] Selecting a Homebrew app fetches its desc through the fake
  runner (`brew info --json=v2 <formula>`) and stores it; the stored
  summary survives rescans; a failed fetch leaves the pane as it was.
- [snap] The detail pane leads with the summary text when one
  exists, and has no Summary section when none does.
Status: done

UX:
- Flow: select an app -> summary paragraph at the top of the detail
  pane (fetched on selection for Homebrew, with a brief
  "Loading summary…" row); no source = no section, no placeholder
- Surface: first section of the detail Form (S-006's surface);
  plain wrapped text, the publisher's own sentence(s)
- States: loading (brew only); empty (section omitted entirely);
  very long sources are capped to the first paragraph by the
  extractor, never raw file dumps
- Words: no new chrome words; the summary is quoted publisher text,
  shown as-is
- Access: summary is one text block in the VoiceOver order, right
  after the app name in the list row

### S-042 Homepage link when the package publishes one
As a non-technical user meeting a package for the first time, I click
its Homepage right in the detail pane and land on its project page in
my browser — no searching for it myself.
Screens: all-light.png (Homepage row in the detail pane)
Depends: S-006, S-031, S-041
Acceptance:
- [unit] npm homepage prefers the manifest `homepage`, falling back
  to `repository.url`, normalized (`git+` stripped, `.git` stripped,
  SSH `git@host:user/repo` becomes https); non-http values yield none.
- [unit] A Swift package's homepage comes from its `origin` remote
  (normalized the same way), falling back to the first github.com
  URL in its README.
- [unit] `brew info` JSON parses to its `homepage` alongside `desc`
  (S-041); a script's homepage is the first URL in its header
  comments, when present.
- [self] Selecting a Homebrew app fetches desc + homepage together;
  stored rows from before this story backfill on launch without a
  rescan, and a rescan never clears a known homepage.
- [snap] The detail pane shows a "Homepage" link row (accent text,
  middle-truncated, full URL in tooltip) when one is known and no
  row at all when none is.
Status: done

UX:
- Flow: select an app -> Homepage row under the summary -> click ->
  default browser opens the project page; PackageHunter stays put
- Surface: labeled link in the detail fields section (S-006);
  standard `Link`, no custom button chrome
- States: no known homepage = no row (same rule as Summary);
  Homebrew row appears after the lazy fetch, like its summary
- Words: label "Homepage"; the link text is the URL itself
- Access: the link is a real button-like control with the full URL
  as its VoiceOver label detail; keyboard reachable in tab order

Detail pane polish (2026-12-15, user-directed follow-up to S-006):
title + summary header block with favorite star, icon+text actions
in a flowing row, Copy Path "Copied" feedback, and Remove moved to
its own red Danger Zone section. Motion tokens in `UI/Motion.swift`.

## M14 — Homebrew packages, not binaries

### S-043 One row per Homebrew formula or cask
As the user, I open the Homebrew page and see one row per formula or
cask — `ada-url`, `lz4`, `xz` — instead of one row per binary those
formulae happen to install (`adaparse`, `lz4c`, `lz4cat`, …), so the
list is the set of packages I installed, and Used By / Remove act on
the package, not on one of its links.
Screens: brew-light.png (seeded formula row with executables), all-light.png
Depends: S-030, S-031, S-041
Acceptance:
- [unit] Scanning a prefix where several bin links point into one
  Cellar formula yields exactly one Homebrew row for that formula:
  name = formula, Path = the Cellar version directory, executables =
  every bin/sbin link path found for it (even when `brew` itself is
  unavailable — grouping needs no network or subprocess).
- [unit] `brew info --json=v2 --installed` parses to one package per
  formula and per cask (name/token, installed version, desc, homepage,
  runtime dependencies with installed flags, Cellar path / app
  artifact, binary artifacts); a scan fed that parse also lists
  library formulae with no bin link, and formula rows carry the
  parsed dependencies — so Used By is computed formula-to-formula.
- [unit] A cask whose artifact is a scanned `.app` bundle merges into
  that bundle's row (Kind Homebrew, also listed on the Apps page);
  cask binary links in the prefix bin fold into the cask row's
  executables instead of appearing as Shell rows.
- [unit] Core marking still protects versioned formulae
  (`openssl@4`, `python@3.15`) under their formula names.
- [self] Stored pre-fix rows (one per bin link) collapse on launch
  into one row per formula at the Cellar path, executables gathered,
  star/selection preserved; selecting a formula whose dependencies
  were never fetched gets them from a single `brew info` call and
  stores them; the removal plan names the Cellar directory plus
  every executable link, and removal still runs exactly
  `brew uninstall <formula>` (casks: `brew uninstall --cask <token>`,
  updates likewise with `--cask`).
- [snap] The Homebrew page lists formula rows, and the detail pane
  shows an "Installed Executables" field (names, comma-joined) for
  formulae/casks that provide commands, and none when they don't.
Status: done

UX:
- Flow: Scan Now (or launch over a pre-fix store) -> one row per
  formula/cask -> select one -> detail shows version, summary,
  Installed Executables, formula-level Dependencies and Used By ->
  Update/Remove run the formula command after confirmation
- Surface: Homebrew sidebar page (S-030's page, now package-shaped);
  detail fields + Dependencies (S-006/S-017); cask apps also appear
  on the Apps page (same row, no duplicate)
- States: brew unavailable at scan time = grouped rows with empty
  dependencies, filled lazily on first selection; library formulae
  show no executables row
- Words: field "Installed Executables"; Kind stays "Homebrew"
- Access: executables list is one text block in VoiceOver order;
  rows keep name + Kind labels

## M15 — Quieter, denser lists

### S-044 List rows show version, summary, and status — not the page's own name
As the user, I scan a page of 49 Homebrew packages at a glance: real
bundle icons, versions, one-line descriptions, and status (outdated,
pinned, dependency) instead of the same "Homebrew" subtitle and a
star on every row, with counts telling me how much is on each page.
Screens: brew-light.png, all-light.png, apps-light.png (bundle icons)
Depends: S-010, S-018, S-043
Acceptance:
- [unit] `brew info --installed` parses outdated (+ stable version),
  pinned, and installed-on-request per package; a scanned brew row
  carries them, and `isOutdated` is true exactly when a newer latest
  version is known (brew textual, npm semver).
- [self] Page counts equal the visible rows per page (All Apps
  excludes bundles/Swift Packages/cask bundles; Apps includes cask
  bundles; Homebrew includes casks); choosing a brew row page keeps
  counts matching `visibleApps`.
- [snap] On Kind pages the row subtitle is version (or
  "installed → latest" when outdated) plus the one-line summary —
  no repeated Kind word; All Apps and Favorites keep the Kind label.
  Pinned and dependency-installed badges appear only when true
  (dependency only once brew has been asked); Core and outdated
  labels stay. The star shows only on hover or when favorited.
  Sidebar rows and the list title carry counts ("Homebrew · 49").
- [snap] App rows show the real bundle icon
  (`NSWorkspace.shared.icon(forFile:)`); other kinds show their
  symbol in a fixed tile. Row insets tighten toward Finder density.
- [manual] A Table view toggle (toolbar + View menu, ⌃⌘T) lists the
  same rows with sortable Name, Version, Size, and Status columns
  (Kind column on All Apps/Favorites); selection and the detail
  pane behave as in List view. No Installed-date column: no source
  gives a trustworthy cross-kind install date (row timestamps are
  scan-insert times).
Status: done

UX:
- Flow: open a page -> counts orient -> scan rows by icon, version,
  summary, status -> hover reveals the star -> optional Table for
  sorting by size/version -> select -> detail pane as before
- Surface: sidebar rows + list rows (S-010's pages); toolbar toggle
  for List/Table (persisted like the sort order)
- States: outdated = accent "old → new"; pinned/dependency = small
  secondary labels with icons, text never color alone; no summary =
  version only; no version/summary on a Kind page = name only
- Words: "Pinned", "Dependency", counts as "<Page> · <n>"
- Access: VoiceOver reads name, Kind, version, status, and summary
  whether or not the star is visible; the favorite action remains
  in the detail pane and row context menu

## M16 — Sidebar structure

### S-045 Grouped sidebar, smart Updates page, Storage page
As the user, I find things in the sidebar the way I think about them:
Library (All Apps, Favorites, Updates Available) for everyday views,
Sources (Apps, Homebrew, npm, Swift Packages, Swift Binaries, Shell)
for where packages came from, and Maintenance (Health, Storage) for
housekeeping — with outdated packages one click away, badged.
Screens: updates-light.png, storage-light.png, brew-light.png (sections)
Depends: S-010, S-018, S-044
Acceptance:
- [self] Page counts: Updates Available counts exactly the apps
  whose `isOutdated` is true (checked npm + brew-reported), and the
  page lists exactly those; Storage counts every found app.
- [snap] The sidebar groups pages under Library / Sources /
  Maintenance section headers in that order; the Updates count is
  accent-colored when non-zero; the Swift page is titled "Swift
  Binaries" (its tooltip names `~/.swiftpm/bin`, distinct from
  Swift Packages checkouts) and the Shell tooltip says what Shell
  holds (unmanaged scripts/binaries in bin folders).
- [snap] Storage groups all found apps by Kind, largest first within
  each group, with each group's total size in its section header;
  an empty store shows the usual empty state.
- [snap] Updates Available with nothing outdated shows "No Updates
  Available" with a Check for Updates action.
Status: done

UX:
- Flow: sidebar section -> page -> (Updates) act on each outdated
  package from its detail pane; (Storage) spot the disk hogs by
  group total, then select to inspect
- Surface: sidebar sections (S-010's pages); Storage reuses the
  list + detail surfaces, grouped like Health
- States: Updates badge accent only when the count is non-zero;
  Storage groups with no apps are omitted
- Words: section headers "Library", "Sources", "Maintenance";
  pages "Updates Available", "Storage", "Swift Binaries"
- Access: section headers are in VoiceOver order; counts keep
  their full labels; Storage rows are the usual selectable rows

## M17 — Detail pane: useful fields first

### S-046 Detail pane leads with useful fields, collapses technical ones
As the user, I open a package and see what matters — version with a
checked time, clickable homepage/source links, license, tap, install
date, how it was installed, size, caveats, services, and clickable
dependency navigation — while paths and symlink trivia fold away.
Screens: all-light.png, brew-light.png (detail pane)
Depends: S-006, S-043, S-044
Acceptance:
- [unit] `brew info --installed` / `brew info` parse license, tap,
  caveats, install time, and linked service status (`brew services
  list --json`); npm manifests parse license and repository URL;
  GitHub repositories yield a `/releases` release-notes link.
- [self] Version and Latest Version render together (`4.1.1_1 →
  4.2.0` only when outdated) with a relative "checked … ago"
  caption when `lastCheckedAt` exists; launch auto-checks stale npm
  apps (cache respected) and brew rows carry the scan time as their
  checked time; selecting a dependency name selects the matching
  found package.
- [snap] The detail pane leads with the description, version/checked
  line, clickable Homepage / Release Notes (npm) or Repository
  (Swift package), License, Tap, Installed date, Install Origin
  (dependency vs on request for brew), Size, Installed Executables,
  Caveats, Service when present; technical fields (Kind, Path,
  Source Folder, Entry Type, Symlink Target, Formula/Cask) live in
  a collapsed "Technical Details" section.
- [snap] "Depends On" and "Used By" are separate sections; found
  packages in the dependency tree are clickable and navigate to
  their own detail. Values are selectable and click-to-copy with
  Copied feedback.
Status: done

UX:
- Flow: select a package -> useful fields up top -> click homepage /
  release notes / repository to open browser -> click a dependency
  to jump to it -> open Technical Details only when debugging paths
  -> click any value to copy it (checkmark confirms)
- Surface: detail pane grouped Form (S-006's surface), existing
  sections kept for Actions and Danger Zone
- States: unchecked shows "Not checked" (rare: auto-check on launch
  with an hour cache); caveats/service rows appear only when brew
  reports them; no dependency = "No dependencies"
- Words: section "Technical Details"; sections "Depends On",
  "Used By"; links "Release Notes", "Repository"; caption
  "checked … ago", "Up to date"
- Access: copyable values are buttons with the value in their label;
  dependency links are buttons named by the dependency; disclosure
  of Technical Details is keyboard reachable

## M18 — Actions, progress, and batch work

### S-047 One prominent action, live progress, batch operations, pinning
As the user, I see one clear primary action, secondary actions, and
the rest in a "…" menu; updates/removals show live inline progress
with output I can expand and toasts when they finish; I can select
several packages and update or remove them together; and I can pin
a Homebrew package so upgrades hold it back.
Screens: all-light.png (detail Actions), brew-light.png (pin, dialog)
Depends: S-019, S-021, S-031, S-033, S-044
Acceptance:
- [unit] `brew pin` / `brew unpin` commands name exactly one package
  (`--cask` for casks); the process runner streams output through
  an `onOutput` callback while still capturing the full result.
- [self] Multi-selection syncs a primary selection, survives page
  pruning and rescans by uuid; the selected batch's updatable and
  removable sets exclude pinned/Core/unmanaged rows; batch removal
  runs one manager command per package sequentially and clears
  removed uuids from the selection; pinning flips `isPinned` and
  persists it, and a pinned package cannot arm an update.
- [self] Update/remove/pin record an operation log (exact command +
  output) and a success/failure toast; cancelling leaves the row
  unchanged and reports cancelled, never a false success.
- [snap] The detail Actions show at most one prominent button (only
  when a known update exists), a few secondary buttons (Check for
  Updates only for unchecked npm, a spinner while checking, Up to
  Date when current, Pin/Unpin for Homebrew), and a "…" menu holding
  Copy Path and Reveal in Finder; no duplicate Favorite button and
  no Danger Zone section — Remove… is a destructive button in
  Actions whose dialog lists the exact files/dependents and the
  exact command that will run.
Status: done

UX:
- Flow: select one package -> prominent Update when outdated ->
  secondary Pin/Check -> "…" for Copy Path/Reveal -> destructive
  Remove… opens a confirmation naming files, dependents, and the
  exact command -> progress inline with Cancel and expandable
  output -> toast on finish; select several (⌘/Shift-click) ->
  batch panel offers Update/Remove for the eligible subset
- Surface: detail Actions section; batch panel in the detail
  column; toasts overlay the detail pane bottom; Update All in the
  toolbar now covers checked npm and brew-outdated packages
- States: running = progress row + Cancel (never a disabled,
  unexplained button); cancelled = toast + log, row unchanged;
  pinned brew has no Update action until unpinned
- Words: menu label "More"; "Up to Date"; toasts "Updated <name>",
  "Removed <name>", "Pinned <formula>" / failure and cancelled
  variants
- Access: progress rows are text + spinner with a Cancel button;
  operation output is selectable text; batch panel rows keep
  name/Kind/version labels

## M19 — Toolbar, search scopes, command palette, filters

### S-048 Clear toolbar actions, scoped search, ⌘K palette, visible filter state
As the user, I can tell Check for Updates, Update All, and Refresh
List apart at a glance, scope a search to All / Installed / Outdated
/ Favorites, jump anywhere with a command palette, and see exactly
which filters and grouping are active.
Screens: all-light.png (toolbar labels, Filter menu state)
Depends: S-009, S-012, S-033, S-044
Acceptance:
- [self] Search scopes filter the page's rows: Installed excludes
  broken links, Outdated keeps only known-newer apps, Favorites
  keeps only starred; the Outdated Only filter and Hide
  Dependencies filter (brew rows installed as dependencies) compose
  with scopes and search text; grouping by Source (Kind) or Tap
  returns labelled groups preserving the current sort.
- [snap] Toolbar Check for Updates, Update All, and Refresh List
  carry distinct symbols, visible title+icon labels, and help text;
  the Sort button names the current order and the Filter button
  shows its active count (or plain "Filter"); the list title shows
  the shown-row count while any filter/scope/search is active.
- [manual] ⌘F focuses the search field; ⌘K opens the command
  palette with autofocused field, ↑/↓ + Return navigation, and
  Escape/click-away dismissal; palette entries run commands (scan,
  check, update all, view-mode toggle, page jumps, sort, filter
  toggles, Settings) and select packages.
Status: done

UX:
- Flow: toolbar labels/tooltips orient -> ⌘F scopes a search ->
  Filter menu toggles outdated/dependencies/grouping with its
  count on the button -> ⌘K palette for jumping/running anything
- Surface: toolbar (distinct titled actions), search field scopes
  (built into the list), Filter/Sort menus (current state shown),
  palette overlay anchored top-center of the main window
- States: no filters = "Filter"; active = "Filter · N" and the
  list title counts shown rows; scope picker rides the search field
- Words: "Refresh List" (the scan, toolbar), "Check for Updates",
  "Update All (N)", scopes All / Installed / Outdated / Favorites,
  filter items "Outdated Only", "Hide Dependencies", grouping
  "Group by: None / Source / Tap"
- Access: every toolbar action has a text label and help; palette
  rows are buttons in tab order with keyboard selection mirrored
  in VoiceOver labels

## M20 — Native action bar

### S-049 One definition of package actions, native header action bar
As the user, I see one native action bar in the detail header — a
single primary slot driven by update state, icon-only Reveal and
overflow, and a separated destructive trash — instead of a web-like
Actions card with equal buttons, a disabled Up to Date, and a
double-affordance More menu. The same action definitions drive the
overflow menu, row context menus, and menu-bar commands.
Screens: all-light.png (header action bar), plus per-state previews
Depends: S-019, S-021, S-047
Acceptance:
- [unit] `UpdateState.resolve` maps updating/checking/failed/
  outdated/checked/unknown inputs to exactly one state; a failed
  state's message is the failure's first line.
- [self] PackageAction availability: update only when `canUpdate`,
  remove only when removable and not operating on that app, pin
  only for Homebrew, homepage only with a resolvable URL; performing
  actions routes to the existing model operations unchanged.
- [snap] The detail header shows one non-wrapping bar: primary
  state slot, Reveal (icon-only, 28pt), one ellipsis.circle overflow
  with hidden menu indicator (Copy Path, Open Homepage when present,
  Pin/Unpin for Homebrew, Favorite toggle), a divider, and a
  borderless red trash — no Actions heading/card, no disabled
  buttons, no duplicate chevron; on narrow widths Reveal folds
  into the overflow via ViewThatFits.
- [preview] Every UpdateState case has a #Preview.
- [manual] Row context menu and Package menu offer the same
  actions; ⌘⌫ removes (confirmation naming package, dependents,
  exact command), ⌘D favorites, ⌥⌘R reveals, ⇧⌘C copies the path.
Status: done

UX:
- Flow: select a package -> read its update state in the header ->
  primary action or status there -> overflow for the rest ->
  trash confirms with exact command -> progress/log in place
- Surface: detail header action bar (single source of truth);
  overflow/context/Package menus reuse PackageAction
- States: unknown/checking/up-to-date/update-available/updating/
  failed per the primary slot; never a disabled placeholder
- Words: "Update to <latest>", "Up to date", "Checked <relative>",
  "Check for Updates", "Checking…", "Retry", "View Log"/"Show Log"
- Access: icon-only controls are ≥28pt with help + labels; the
  up-to-date status reads as one VoiceOver phrase

## M21 — Row menus and first-scan experience

### S-050 Applicable-only row context menu; skeleton first scan over cached results
As the user, I right-click any row and see only the actions that
apply to that package — Update, Favorite, Reveal, Copy Path, Open
Homepage, Remove — and on first launch I see skeleton rows with
progress while the initial scan runs, after which results are
cached so the app opens instantly on the stored list.
Screens: all-light.png (scanning skeleton via APP_FORCE_SCANNING=1)
Depends: S-003, S-007, S-049
Acceptance:
- [self] `contextActions` for an outdated npm package without a
  homepage is exactly [update, favorite, reveal, copyPath, remove];
  a Core package with a homepage drops remove and gains
  openHomepage; scan policy still scans only an empty store.
- [snap] With scanning forced and an empty store, the list shows
  spinner + "Scanning… N found" and skeleton rows instead of the
  empty state; with results present the list is unchanged.
Status: done

UX:
- Flow: right-click a row -> only applicable actions -> run;
  first launch -> skeletons + progress -> rows replace them ->
  later launches open on the cached store with no scan
- Surface: row context menus (List, Table, Health, Storage);
  list body on first scan
- States: applicable set varies per row (pinned brew has no
  Update, Core has no Remove, no homepage URL hides Open Homepage)
- Words: menu items keep PackageAction titles ("Remove from
  Favorites" when starred)
- Access: skeleton rows are hidden from VoiceOver; the scanning
  row announces count as before

## M22 — Cleanup pass and Bun

### S-051 List/detail cleanup: no duplicated status, consistent copy affordances
As the user, the detail pane doesn't repeat itself: the header
action bar owns update status, so the Version field shows just the
version; and copy glyphs remain only on Path and Source Folder.
Screens: all-light.png, brew-light.png (detail fields)
Depends: S-046, S-049
Acceptance:
- [snap] The Version field shows only the installed version (no
  old→new arrow, no checked caption, no Update Available label —
  the header slot carries all of that); Tap, Installed Executables,
  and Service are plain selectable text; the batch panel has no
  "Actions" heading.
Status: done

UX:
- Flow: unchanged; one owner per fact (header = status, fields =
  facts, Technical Details = paths with copy)
- Surface: detail fields section; batch panel
- States: unchanged otherwise
- Words: no new words; removed duplication only
- Access: values remain selectable text

### S-052 Bun packages: own Kind, own manager routing
As a Bun user, I see `bun add -g` packages on their own Bun page
with version, dependencies, and summaries, and I can check, update
(`bun add -g <pkg>@latest`), and remove (`bun remove -g <pkg>`)
them through Bun itself — not npm, whose prefix is unrelated.
Screens: bun-light.png (seeded cowsay)
Depends: S-005, S-016, S-018, S-019, S-021
Acceptance:
- [unit] A bin link in `~/.bun/bin` (or any scanned folder) whose
  target resolves into `<bun>/install/global/node_modules/<pkg>`
  classifies Kind Bun with manifest version/deps/summary/name;
  the `bun` binary itself stays Shell/Core.
- [unit] Bun commands are exactly `bun add -g <pkg>@latest` and
  `bun remove -g <pkg>`, with `bun` resolved sibling-first, then
  `~/.bun/bin`, then Homebrew prefixes — never PATH.
- [self] Update/remove/check flows route Bun rows to Bun (fake
  runner), latest-version checks include Bun rows against the npm
  registry, and the Sidebar gains a Bun page under Sources.
- [manual] Deferred (no Bun on this Mac): install Bun, `bun add -g
  cowsay`, rescan — it lists on the Bun page; update/remove through
  the app work and the next scan shows no trace.
Status: done

UX:
- Flow: scan -> Bun page (or All Apps) -> select -> header slot
  check/update as npm -> trash confirms `bun remove -g <pkg>`
- Surface: sidebar Sources gains "Bun" between npm and Swift
  Packages; Kind label "Bun"; detail fields identical to npm
- States: no Bun installed = an empty Bun page with Scan Now
- Words: Kind/page "Bun"
- Access: same labels/announcements as npm rows

## M23 — Duplicates, safely

### S-053 Group npm/Bun bin links by package folder; leave the rest alone
As the user, a multi-bin npm package (`npm` + `npx`) is one row —
one package, one update, one truthful removal plan listing every
bin link — while the same package installed twice (fnm vs
Homebrew) stays two rows, and Shell links sharing a target stay
separate rows explained by Health → Shadowed Commands.
Screens: all-light.png (one npm row per install)
Depends: S-043 (brew grouping pattern), S-052
Acceptance:
- [unit] Two bin links into one existing package folder group into
  one npm (and Bun) row at the folder path with both executables;
  the same package name in two prefixes stays two rows; a broken
  link whose folder is gone stays an ungrouped Symlink row.
- [self] Stored per-bin npm rows collapse on launch into the
  grouped row (star/selection/latest preserved); a grouped row's
  removal plan lists the package folder plus every bin link.
- [snap] All Apps shows one row per npm install; the detail pane
  lists all of the package's executables.
Status: done

UX:
- Flow: scan/launch -> grouped rows (collapse applied to stored
  rows too) -> select -> executables listed -> Remove… confirms
  with the full file list and one uninstall command
- Surface: list rows (npm/Bun kinds); detail Installed Executables
- States: broken npm links stay visible as broken (Health);
  distinct installs never merge
- Words: no new words
- Access: grouped row reads name, Kind, version as before

## M24 — Truthful detail pane

### S-054 Core callout says what is actually blocked
As the user, on a Core package I see one prominent callout at the
top of the detail card saying removal is disabled — and, for
managed kinds, that updates run through the Update button's
manager — instead of a footnote under the fields contradicting
the working Update button above it. A pinned, outdated brew
formula never shows a dead Update button.
Screens: brew-light.png (APP_CORE_DETAIL=1: Core git, outdated)
Depends: S-044 (Core marking), S-049 (update slot), S-047 (pin)
Acceptance:
- [self] `coreMessage` names the manager for npm/Bun/Homebrew/git
  Core rows ("removal is disabled. Updates run through …") and
  the installer for unmanaged Core rows; Core rows keep Update
  and never gain Remove.
- [self] A pinned, outdated brew row resolves to no update
  action in the header slot (never a button that no-ops).
- [snap] The Core callout sits in the header card above the
  action bar; the outdated Core brew detail shows the callout
  and the working "Update to …" button together, light and dark.
Status: done

UX:
- Flow: select Core package -> callout under the title explains
  the block before the action bar -> Update (managed) confirms
  with the exact manager command as before
- Surface: detail header card; the fields section loses its
  caption row
- States: unmanaged Core (Shell/App) has no update promise;
  pinned brew shows no dead primary action
- Words: "Core app — removal is disabled. Updates run through
  npm." (manager named per kind)
- Access: callout is one combined accessibility element

### S-055 Summaries are plain text, clamped with Show more
As the user, a package summary never shows literal `**` markdown
markers — in the detail pane, list rows, VoiceOver, or the CLI —
and a long summary in the detail pane clamps to about 3 lines
with a Show more toggle instead of pushing the actions down.
Screens: all-light.png (long seeded eslint summary, clamped)
Depends: S-041 (summaries), S-046 (detail fields)
Acceptance:
- [unit] Inline markdown (`**…**`, `__…__`, `*…*`, `_…_`, `` `…` ``,
  `~~…~~`, links, HTML tags) strips to its text at every
  ingestion point (README, npm manifest, brew desc); unpaired
  markers and identifier underscores survive.
- [self] A stored summary containing `**` is cleaned on launch
  (refreshCoreMarking), so list/detail/accessibility never show
  markers even for rows stored before this change.
- [snap] The detail pane clamps a long summary to 3 lines with
  "Show more"; short summaries show no toggle; list rows stay
  one-line plain text.
Status: done

UX:
- Flow: select package -> summary (plain text, max 3 lines) ->
  Show more expands in place, resets on selection change
- Surface: detail header summary; list caption unchanged
- States: toggle only when the text can actually truncate;
  loading state unchanged
- Words: "Show more" / "Show less"
- Access: toggle is a real button with its own label; VoiceOver
  reads the plain summary

## M25 — Detail pane at a glance

### S-056 Version arrow, Latest, bump badge, and title badges
As the user, the detail pane shows at a glance what is installed
and what is newer — `0.34.6 → 0.37.0` with a Minor badge, a
visible Latest row — and small badges under the title summarise
version, source, and the active Node version.
Screens: all-light.png (eslint 9.0.0 → 9.16.0, Minor badge)
Depends: S-046 (detail fields), S-049 (update slot)
Acceptance:
- [unit] VersionBump classifies installed→latest as Major /
  Minor / Patch (nil when not newer or unparseable).
- [snap] An outdated row's Version reads installed → latest;
  the Latest row appears whenever a latest version is known.
- [snap] Title badges show version, source (Kind), and Node
  version (npm/Bun rows with a resolvable sibling node);
  outdated rows show the arrow and bump badge.
Status: done

UX:
- Flow: select package -> badges under the title identify it ->
  Version row compares installed to latest -> header slot still
  owns the Update action
- Surface: detail header (badges), fields section (Version/Latest)
- States: unknown version = no version badge; no newer version =
  plain version, no badge; Node badge only when resolvable
- Words: "Latest", badges "Major" / "Minor" / "Patch"
- Access: badges read as plain text; bump meaning also carried
  by the arrow text

### S-057 Labeled link buttons and a checked Requires Node
As the user, Homepage / Release Notes / Repository are labeled
buttons instead of raw URLs, and the runtime row is "Requires
Node" with a green check or red cross against the active Node
version found beside the package's own manager.
Screens: all-light.png (eslint links + green Node check)
Depends: S-042 (homepage links), S-046 (Needs row)
Acceptance:
- [unit] NodeRuntime parses the version out of fnm/nvm/Cellar
  node paths, finds the active version beside a bin folder, and
  evaluates engines ranges (`>=`, `^`, `~`, bare, `x`, `||`)
  against it; non-node engines in the requirement are ignored.
- [unit] Release-notes/repository URL derivation is unchanged
  (S-046 tests); link buttons carry the destination as help text.
- [snap] Links render as labeled buttons ("Homepage ↗",
  "Release Notes ↗"); eslint shows "Requires Node ^18.18.0 ||
  ^20.9.0 || >=21.1.0" with a green check for Node 22.x.
Status: done

UX:
- Flow: select npm/Bun package -> Requires Node row shows the
  range, then ✓/✗ with the active version beside it
- Surface: fields section (link row, Requires Node row)
- States: no active Node found = "Active Node unknown", no
  colored verdict; non-Node requirements keep the Needs label
- Words: "Requires Node", link titles "Homepage", "Release
  Notes", "Repository"
- Access: verdict icon + version text read together ("Node
  22.22.3" beside the requirement); color never alone

### S-058 One compact Dependencies section; selectable info rows
As the user, Depends On and Used By live in one Dependencies
section — one line when both are empty instead of two empty
cards — and every info value in the grouped Form can be copied
by selecting it, like System Settings.
Screens: shell-light.png (one-line Dependencies), all-light.png
Depends: S-046 (dependency sections)
Acceptance:
- [snap] Both groups still render with their content under one
  heading; the empty state is a single secondary line.
- [snap] A package with neither group shows one compact
  section; eslint shows both groups under one heading.
- [snap] All remaining plain-text field values (Latest,
  Requires Node, Installed As included) are selectable.
Status: done

UX:
- Flow: select package -> Dependencies section (groups appear
  only when they have content) -> values copy via selection
- Surface: detail Form, one Dependencies section
- States: brew deps loading row unchanged; empty = one line
- Words: "Dependencies", group captions "Depends On" / "Used By"
- Access: dependency buttons unchanged; empty line is text

## M26 — Toolbar breathing room

### S-059 List controls move to the list pane; toolbar keeps maintenance
As the user, the window toolbar never squeezes its labeled
buttons into overlapping capsules: the controls that act on
the list (view mode, Filter, Sort) sit in a slim row at the
top of the list pane with their full labels, and the toolbar
keeps only Check for Updates, the prominent Update All, an
icon-only Refresh, and search.
Screens: all-light.png, npm-dark.png; narrow-window capture
Depends: S-044 (view modes), S-048 (filter/sort controls)
Acceptance:
- [snap] At default width the toolbar shows no overlapping
  capsules; at minimum window width (760pt) it still does not.
- [snap] The list control row shows on normal and Storage
  pages (toggle disabled on Storage) and not on Health;
  Filter keeps its active-count label; Sort keeps its value.
- [self] The moved controls bind the same model state as the
  old toolbar items (existing filter/sort/view checks pass);
  Update All remains the disabled-when-empty confirmation flow.
Status: done

UX:
- Flow: window opens -> toolbar holds maintenance actions ->
  list row filters/sorts/views the list below it
- Surface: window toolbar (trailing), list pane top row
- States: Update All filled/prominent when pending work
  exists, plainly disabled when none; Refresh icon-only with
  help tip and ⌘R unchanged
- Words: no new words; "Refresh List" lives in help/accessibility
- Access: icon-only Refresh keeps its accessibility label;
  moved menus keep their labels and active-count announcements

## M27 — Rust cargo binaries

### S-060 Cargo-installed binaries: discover, explain, update, remove
As a Rust user, binaries installed with `cargo install` appear
on their own Rust page with crate name (ripgrep, not its `rg`
bin), version from cargo's own install record, and summary —
and I can update (`cargo install <crate> --force`) and remove
(`cargo uninstall <crate>`) them through Cargo itself, while
rustup proxies (cargo, rustc, …) are Core and never offered
removal. Toolchains and project checkouts are out of scope.
Screens: rust-light.png (seeded ripgrep: rg bin, Major update)
Depends: S-052 (Bun managed-kind pattern), S-049 (action bar)
Acceptance:
- [unit] `.crates2.json` (captured from cargo 1.100) and legacy
  `.crates.toml` parse to crate/version/bins; two bins of one
  crate group into one row; rustup proxies classify Core;
  manual binaries in `~/.cargo/bin` stay individual rows with
  no crate; Cargo commands are exactly `install --force` /
  `uninstall`; crates.io `max_stable_version` parses.
- [self] A grouped Rust row updates via `cargo install
  <crate> --force` and removes via `cargo uninstall <crate>`
  (fake runner), its removal plan lists every bin file, and
  update checks route Rust rows to crates.io.
- [manual] Verified live with a temporary minimal rustup +
  local two-bin crate (install/update/uninstall, schema
  captured), then the toolchain was removed: no trace left
  on this Mac. A real registry crate's update/remove on a
  Rust machine remains the standing check.
- [snap] Rust page lists the seeded crate grouped by crate
  name; detail shows Latest, bump badge, and link buttons.
Status: done

UX:
- Flow: scan -> Rust page -> select -> header slot checks
  crates.io / updates via cargo -> trash confirms
  `cargo uninstall <crate>` with every bin file listed
- Surface: sidebar Sources gains "Rust"; Kind label "Rust";
  Technical Details shows the Crate when it differs from the
  row name
- States: proxies/manual binaries have no Update/Remove;
  unknown crate = version "—", discover-only
- Words: Kind/page "Rust", field "Crate"
- Access: same labels/announcements as other managed kinds

## M28 — Python and uv

### S-061 uv tools managed; Python interpreters explained
As the user, tools installed with `uv tool install` appear on
their own Python page named by tool (ruff, not its bin) with
version, summary, and size from their uv venv — updatable
(`uv tool upgrade`) and removable (`uv tool uninstall`)
through uv, latest-checked against PyPI — and uv/pyenv/mise/
asdf Python installs appear as interpreter rows with real
sizes, so no 84 MB install hides behind a bare bin link.
Brew Pythons stay on the Homebrew page. Interpreter
update/remove is deferred (provider-specific surgery).
Screens: python-light.png (APP_PYTHON_DETAIL=1: ruff)
Depends: S-060 (managed-kind pattern), S-049 (action bar)
Acceptance:
- [unit] uv receipts (captured from uv 0.13.1, path + registry
  shapes) and dist-info METADATA parse to tool/version/bins;
  tools group by venv dir; interpreter installs dedupe by
  canonical path (uv alias symlinks) and bin links into them
  fold away; uv commands are exactly `tool upgrade` /
  `tool uninstall`; PyPI `info.version` parses.
- [self] A uv tool row routes checks to PyPI, updates via
  `uv tool upgrade` and removes via `uv tool uninstall` (fake
  runner), its plan lists the venv dir plus every bin; an
  interpreter row offers no update/check/remove.
- [manual] Verified live with a temporary local path tool and
  the real `ruff` from PyPI (install/list/upgrade/uninstall,
  receipt shapes captured), both uninstalled afterwards.
- [snap] Python page lists the seeded tool and interpreter;
  the tool detail shows Latest, bump badge, and link buttons.
Status: done

UX:
- Flow: scan -> Python page -> uv tool: header slot checks
  PyPI / upgrades via uv -> trash confirms
  `uv tool uninstall <tool>`; interpreter: identify, reveal,
  done
- Surface: sidebar Sources gains "Python"; Kind "Python";
  Technical Details shows Tool/Provider as applicable
- States: path-sourced tools upgrade from their recorded
  source like registry ones; interpreters discover-only
- Words: Kind/page "Python", fields "Tool" / "Provider"
- Access: same labels/announcements as other managed kinds;
  interpreter rows read provider + version

## M29 — Settings entry point and appearance mode

### S-062 Sidebar Settings link; System/Light/Dark appearance
As the user, I can always reach Settings from a link pinned
at the bottom of the sidebar (under Storage, with its ⌘,
shortcut shown), and in Settings > Appearance I can choose
System, Light, or Dark — applied immediately and remembered
across launches.
Screens: all-light.png (sidebar footer), settings-appearance-light.png
Depends: S-045 (sidebar), accent picker (Settings > Appearance)
Acceptance:
- [self] The appearance mode persists in UserDefaults and maps
  System->nil / Light->.light / Dark->.dark color schemes.
- [snap] The Settings footer row is pinned below the sidebar
  list on every page (light and dark); Settings > Appearance
  shows the segmented System/Light/Dark picker above the
  accent picker; snapshot light/dark captures still render
  per-mode scenes.
- [manual] Choosing Dark flips the running window at once;
  choosing System resumes following the Mac. Footer click
  opens the Settings window.
Status: done

UX:
- Flow: sidebar bottom -> Settings -> Appearance -> pick
  mode -> every window restyles immediately, no relaunch
- Surface: sidebar footer (pinned under the list, divider
  above it); Settings > Appearance first row
- States: System = follow macOS (the previous behaviour and
  the default); snapshot mode ignores the preference so
  captures stay per-mode
- Words: "Settings" footer with ⌘, hint; picker "System /
  Light / Dark"
- Access: footer is a real button with label + help; picker
  is a labeled segmented control

## M30 — One accent everywhere

### S-063 Sidebar icons follow the chosen accent
As the user, every sidebar icon — Sources pages, Library,
and the Settings footer — renders in the accent color I
picked in Settings > Appearance, instead of the Mac's system
blue, so the whole window reads as one themed app.
Screens: all-light.png with APP_ACCENT=mint
Depends: accent picker (ThemeStore), S-045 (sidebar)
Acceptance:
- [snap] With APP_ACCENT=mint, sidebar icons render mint in
  light and dark (not system blue); the selected row's icon
  stays legible on its highlight; titles remain aligned in
  one column; the snake mark follows suit.
- [snap] With the default system accent, sidebar icons match
  the Mac accent as before.
Status: done

UX:
- Flow: pick accent in Settings > Appearance -> sidebar
  icons recolor at once with everything else
- Surface: sidebar rows + Settings footer icon
- States: selected row icon uses the label color on the
  neutral sidebar highlight (the system renders it there)
- Words: no new words
- Access: decorative icons stay hidden from VoiceOver
  labels (row labels unchanged)

## M31 — Responsive toolbar

### S-064 Toolbar labels adapt to window width in three tiers
As the user, the toolbar reads at any window size: wide gets
[Refresh] [Check for Updates] [Update All (n)] [Search];
medium shortens to Update (n) with a shorter search field;
narrow collapses to [Refresh] [check icon] [downloading-count
icon] [search icon] — never overlapping capsules.
Screens: narrow/medium/wide window captures (760/1100/1400pt)
Depends: S-059 (toolbar slimming)
Acceptance:
- [snap] At 1100pt the cluster reads Refresh, Check for
  Updates, Update (n), Search field; at 1400pt Update All (n);
  at 760pt icon+count forms with no overlap in either mode.
- [self] Tier thresholds derive from the measured window
  width stored on the model; switching tiers changes labels
  only — actions, help, and accessibility labels are
  identical at every tier.
Status: done

UX:
- Flow: resize window -> toolbar relabels itself at the
  breakpoints (>=1350 wide, >=1000 medium, below narrow)
- Surface: window toolbar trailing cluster + search field
- States: Update shows its pending count at every tier
  (icon-only when none are pending, still disabled)
- Words: "Check for Updates" (all registries, not npm-only),
  "Update All (n)" -> "Update (n)" -> count only
- Access: full labels in help tips and VoiceOver at all tiers

## M32 — Calmer toolbar

### S-065 Compact grouped toolbar cluster
As the user, Refresh, Check, and Update sit in one grouped
glass cluster with compact labels — Refresh icon, check icon
at medium/narrow, Update as accent-tinted text without the
filled pill — so the toolbar stays light and nothing merges
or overlaps at any width. Full text returns only when wide.
Screens: default (medium), 760pt narrow, 1500pt wide captures
Depends: S-064 (tiers)
Acceptance:
- [snap] At 1100pt the cluster reads [refresh][check icon]
  [Update (n)] in one glass pill with the search field
  beside it; at 760pt the same cluster with icon+count
  Update; at >=1350pt full Check/Update All text returns.
- [snap] No filled green pill; Update's accent tint and
  count still distinguish it; disabled (no pending) dims.
Status: done

## M33 — Ask AI assistant

### S-066 Ask AI: grounded explanations in a trailing inspector
As the user, I can ask about the selected package from a
trailing inspector (sparkles toolbar item, overflow/context
menus, Option-Command-I) and get answers grounded in what
PackageHunter already knows: what it does, whether removing
it is safe, and whether updating is worthwhile. The AI
explains; the app decides — verdicts are clamped in code
(Core items and packages with dependents can never be
"safe to remove", incomplete context becomes "unsure"), and
suggested actions only press the existing Update/Remove
buttons with their confirmations. One persisted thread per
package; typed answers cached per version + dependents.
Providers: Apple Intelligence on-device, OpenAI, Anthropic,
OpenRouter, Grok, Mistral, Gemini, Ollama, LM Studio, and
custom OpenAI-compatible endpoints, keys in the Keychain,
feature off by default (Settings > AI). Narrow windows get
the same pane as a sheet instead of squeezed columns.
Screens: inspector empty thread (chips), streaming, verdict
card, error states, narrow sheet; Settings > AI tab
Depends: S-049 (PackageAction), S-064 (window tiers)
Acceptance:
- [test] PackageContext redacts /Users/<name> to ~ in every
  field and its JSON; the verdict clamp keeps Core and
  depended-on packages at keep and incomplete data at
  unsure; untrusted text is delimited with an explicit
  ignore-instructions rule (17 Kit tests).
- [self] Context for a Core row clamps safe_to_remove to
  keep/none; the action offers only the five read-only
  tools (113 app checks).
- [live] Toolbar sparkles opens/closes the inspector at
  1292pt with header, What's shared, context chips, and
  input; Package menu Ask AI (⌥⌘I registered, shown in the
  menu) toggles it too. Synthetic keystrokes do not reach
  menu shortcuts in this automation environment.
Status: done

### S-067 Resizable Ask AI panel with remembered width
As the user, I can drag the panel's leading edge to give
Ask AI more room (up to 720pt), and it reopens at the
width I left it. (The .inspector column ignored every
width it was given — preference, content frame, autosave
clearing, all verified live — so the pane is a trailing
overlay panel over the detail column with its own drag
handle; narrow windows still get the sheet.)
Acceptance:
- [live] Dragging the handle widened the pane 600 -> 680pt
  past the old 480pt cap; the width persisted to
  ai.panelWidth and a preset 600pt was honored on launch.
- [self] Widths clamp to 300...720 (0 reads as the 340
  default); the narrow-window sheet is unaffected.
Status: done

## M34 — Release

### S-040 Open-source 1.0 release
As the user, I can download PackageHunter from GitHub (DMG or a
one-line shell installer), read a README that shows everything
it manages and why it's safe, and build it from source under MIT.
Settled decisions: name PackageHunter, bundle ID
com.jwhijazi.packagehunter, version 1.0.0, ad-hoc signed for now
(Gatekeeper first-launch steps documented; notarization needs a
paid Developer ID and changes nothing in the app). The design
audit for this milestone happened incrementally — every page was
snapshot-checked in light and dark as it was built.
Acceptance:
- [release] DMG built by tools/release.sh (ad-hoc codesign
  verified, hdiutil verify VALID, SHA-256 published) attached
  to GitHub Release v1.0.0 at jwhijazi/packagehunter.
- [live] install.sh fetched from raw GitHub installs the app,
  clears quarantine, links the CLI, and launches it.
- [repo] README.md with screenshots (hero, Ask AI, updates,
  storage), feature matrix, safety model, install paths, FAQ;
  LICENSE (MIT, jwhijazi); CHANGELOG.md 1.0.0 entry.
Status: done

## Later

- Notarized builds once a paid Apple Developer account exists;
  optional Homebrew cask tap.

## Dropped

- Installing brand-new packages or browsing a registry store — managing
  found packages is in, shopping is not.
- Removing shell/Swift binaries by deleting files directly (no manager
  owns them; S-031 is the safe path for Swift source packages).
- Editing PATH, shell config, or npm config.
- Running a found command from inside PackageHunter.
- Accounts, sharing, teams, sync, iCloud.
- Telemetry and analytics.
- Windows and Linux builds.
