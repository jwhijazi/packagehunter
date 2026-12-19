# Glossary

One name per idea, everywhere on screen. Started by the `ux-design` pass
for milestone 1; later stories add terms before they are built.

## Things

| Term | Means | Not |
| --- | --- | --- |
| App | One installed thing PackageHunter found: an app bundle, an npm package's command, a shell command, or a Swift binary | tool, package, item, entry |
| Kind | Where an app came from: `npm`, Shell, Swift, Homebrew, App, or Swift Package | source, type, ecosystem |
| Source Folder | The folder PackageHunter scanned and found the app in, for example `/opt/homebrew/bin` | location, directory |
| Entry Type | What the file on disk is: App Bundle, Binary, Script, or Symlink | format, nature |
| Size on Disk | Total bytes the app's own files occupy; symlink targets outside the app are not double-counted | Weight, Footprint |
| Version | The installed version, when the app carries one (npm: from its `package.json`); otherwise "—" | Build |
| Latest | The newest version the manager knows, shown beside Version with a Major/Minor/Patch badge when it is newer | Newest Version |
| Requires Node | A package's Node engines range, with a green check or red cross against the Node beside its own manager | Needs, Node Requirement |
| Latest Version | The newest version the registry reports, shown only after a check | Newest, Remote Version |
| Dependency | Something an app needs in order to run, nested as deep as it goes | Requirement (a runtime need is shown as its own line) |
| Used By | The found apps whose dependency tree contains this app | Dependents, Blockers |
| Core | A foundation app other tools rely on (brew, node, npm, git, shells, python…). It can be updated, but PackageHunter never removes it | Essential, System, Protected |
| Summary | The publisher's own one-paragraph description of an app, from its manifest, README, or brew info; absent when no local source has one | Description (the field), About |
| Homepage | The project's own page on the web, when a local source publishes one; opens in the default browser | Website, URL |
| Formula | A Homebrew package by its Cellar name (`openssl@4`, `ada-url`) — one row per formula, however many commands it installs | Binary, link |
| Cask | A Homebrew package installed outside the Cellar (mostly `.app` bundles), managed with `brew --cask` | App (the bundle), token |
| Installed Executables | The commands a package provides (`adaparse, adig` for `ada-url`), shown in its detail pane | Binaries (on screen), commands folder |
| Pinned | A Homebrew package `brew pin` holds back from upgrades until unpinned | Locked, frozen |
| Dependency (installed as) | A Homebrew package that arrived because something else needs it, not because the user asked for it | Transitive, indirect |
| Table view | The list as sortable columns (Name, Version, Size, Status), toggled from the toolbar or ⌃⌘T | Grid |
| Technical Details | The collapsed detail section holding Kind, Path, Source Folder, Entry Type, Symlink Target, and Formula/Cask | Advanced, Debug |
| Release Notes | The GitHub `/releases` page for an npm package's repository, linked from the detail pane | Changelog (the label always reads Release Notes) |
| Installed As | For Homebrew rows: On request (you installed it) or Dependency (another package needed it) | Explicit, Automatic |
| Pinned (action) | Holding a Homebrew package at its installed version with `brew pin` until unpinned; unrelated to Favorite stars | Held, Frozen (on screen) |
| Operation Output | The expandable log of the exact manager command and its streamed output for an update, removal, or pin | Console, Terminal (in-app) |
| Selected (batch) | The set of packages chosen with ⌘/Shift-click; batch actions apply to the eligible subset | Checked, Marked |
| Refresh List | Rescan the known folders and rebuild the list (the toolbar action formerly Scan Now) | Rescan (toolbar), Reload |
| Command Palette | The ⌘K overlay for running commands and jumping to packages by name | Spotlight (in-app), Quick Actions |
| Search Scope | All / Installed / Outdated / Favorites narrowing inside the search field | Segment, Tab |
| Bun | Packages installed globally with Bun (`bun add -g`, under `~/.bun/install/global`), managed by Bun itself — not npm | Bun (app), bunx |
| Rust | Binaries installed with Cargo (`cargo install`, under `~/.cargo/bin`), managed by Cargo itself; named by crate, not bin (ripgrep, not `rg`) | Cargo, crates.io |
| Crate | The Rust package a cargo-installed binary came from, with the version Cargo recorded for it | Rust Package (the row is the crate) |
| Python | uv tools (managed by uv) and Python interpreter installs from uv/pyenv/mise/asdf (explain-only); Homebrew Pythons stay on the Homebrew page | uv, CPython |
| Updates Available | The Library page listing everything with a newer version known — checked npm updates and brew-reported outdated formulae/casks | Pending Updates |
| Storage | The Maintenance page grouping every found app by Kind, largest first, with each group's total size | Disk Usage |
| Swift Binaries | Commands installed with `swift package install` (`~/.swiftpm/bin`) — the Kind "Swift"; not Swift Packages, which are source checkouts | Swift (page title) |

## Actions

| Term | Means | Not |
| --- | --- | --- |
| Scan | Look through the known folders and rebuild the list of apps | Refresh, Update, Sync |
| Scan Now | The button that starts a scan | Refresh Now |
| Search | Type-ahead filtering of the list by app name | Filter (filtering is by Kind) |
| Check for Updates | Ask the registry for the Latest Version of one app, or of all npm apps | Refresh Versions |
| Update Available | The state when Latest Version is newer than Version; shown with a label, never color alone | Outdated badge dot |
| Update | Bring one npm app to its Latest Version by running the manager's update | Upgrade |
| Remove | Delete one npm app completely — its package folder and bin links — after the confirmation lists them | Uninstall (in menus), Delete (only the confirmation names files) |
| Remove Package | The confirmation button that removes the listed files | Yes, OK |
| Reveal in Finder | Show the app's file in a Finder window | Show, Open |
| Copy Path | Copy the app's full path to the clipboard | Copy Location |
| Favorite | Star an app so it appears on the Favorites page | Star (verb only where the star button is) |
