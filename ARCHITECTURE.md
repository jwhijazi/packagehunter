# Architecture

Two targets, one direction: the app depends on the Kit, never the
reverse.

```text
PackageHunter (SwiftUI app, @MainActor) -> PackageHunterKit (pure logic)
```

## PackageHunterKit

Foundation-only logic with no SwiftUI or SwiftData, so `swift test`
drives it with fixtures: `FolderScanner` (known folders, classification,
sizes, versions, dependency trees), `ItemTitle`. Registry fetching for
update checks lives here behind the `RegistryFetching` seam (production
`URLSession` adapter here, fixture adapter in tests).

## PackageHunter (app)

- `Models.swift` — `DiscoveredApp` (@Model) and `AppModel`, the single
  `@MainActor @Observable` store: scan orchestration, page/search/sort
  funnel (`visibleApps`), favorites. Selection is the app's stable
  `uuid`, never a `PersistentIdentifier`.
- `AppOperations.swift` — `extension AppModel` with the maintainer
  operations: update checks, Used By, update, and removal. Stored
  state for them is declared in `Models.swift`.
- Views: `ContentView.swift` (sidebar + list + rows), `DetailView.swift`
  (detail pane, dependency tree, update/remove confirmations),
  `SettingsView` with `UI/Theme` accents and `UI/Grid` spacing tokens.
- Test seams (template env modes): `APP_STORE` (isolated store),
  `APP_SEED`, `APP_SNAPSHOT` + `tools/snap.sh`, `--selftest`,
  `APP_FORCE_SCANNING`, `APP_DISABLE_SCAN`, `APP_SEARCH`, `APP_SORT`.

## Rules

- New SwiftData fields always carry defaults so existing stores load.
- Scanner/registry logic goes in the Kit first, with fixture tests;
  disk and network seams get a second (test) adapter before callers
  depend on them.
- File-size norms (from the milestone check-ins): act when a file
  passes 600 lines; split a view file when its feature moves in.
