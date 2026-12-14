# Architecture review — 2026-12-14 (after M2)

Survey: `Sources/` is 2,309 lines across 15 files; the largest is
`PackageHunterKit/Scanner.swift` (426), then `ContentView.swift` (345) and
`Models.swift` (300). No file is near the 600-line trigger. Hot spots by
churn: `ContentView.swift`, `Models.swift`, `SelfTest.swift`.

## Select apps by their stable id  [Strong]

Files: `Sources/PackageHunter/Models.swift`, `ContentView.swift`,
`SeedData.swift`
Signal: the same area (selection) appears twice in `docs/FIXLOG.md`, and
the swift-swiftui skill warns that `persistentModelID` changes on first
save and breaks selection lookups.
Problem: `AppModel.selection` is a `PersistentIdentifier`. Every rescan
deletes and re-inserts all rows, so the selection logic must remap by
path after each scan, and any future save-timing change can strand it.
Each `DiscoveredApp` already carries a `uuid` that `replaceAll` preserves
by path across rescans.
Proposal: make the interface `var selection: UUID?`, tag rows with
`app.uuid`, and look the detail pane up by `uuid`. `replaceAll` then
needs no remap: a preserved uuid keeps the selection pointing at the
same app; a vanished app's uuid simply finds nothing.
Benefits: locality — selection survival stops depending on save timing
and rescan internals; the path-remap code in `replaceAll` disappears.
Proof of same behavior: `swift test` (8), `tools/selftest.sh` (selection
checks), seeded snapshots (`all-light.png` detail still shows eslint).
Plan: one commit — Models, list tags, detail lookup, seed; then re-run
tests, self-test, snapshots.

## Move filter/sort pure logic into the Kit  [Worth exploring]

Files: `Sources/PackageHunter/Models.swift` (`visibleApps`, `sorted`)
Signal: pure logic inside a `@MainActor` store; tests cannot compile it
alone, so it is covered only by the in-app self-test.
Problem: page/search/source filtering and ordering are plain value
rules trapped behind `@Model` objects in the app target.
Proposal: a Kit `AppFilter` over a small value view of an app (name,
kind label, source folder, starred, size), unit-tested without SwiftData.
Benefits: leverage — the rules get fast unit tests; the self-test
shrinks to store behavior.
Proof of same behavior: existing self-test checks moved to Kit tests.
Plan: defer until a third filter dimension appears; the self-test
covers the current two honestly.

## Split ContentView when the detail pane grows  [Speculative]

Files: `Sources/PackageHunter/ContentView.swift` (345 lines)
Signal: none yet — below every size trigger.
Problem: M3/M4 will add update/remove UI to `AppDetail`; the file could
pass 400 lines and blur list/detail responsibilities.
Proposal: when that happens, move `AppDetail` + `DependencyRow` to
`DetailView.swift`. Not now.
Benefits: locality per feature folder, per the architecture notes.
Proof of same behavior: snapshots per page.
Plan: revisit at the M4 check-in.

## Considered, not recommended

- Splitting `Scanner.swift` (426 lines): it is one cohesive module
  (types, folder scan, sizes, manifest tree) and passes the deletion
  test — its complexity would spread to every caller if dissolved.
- New targets (AppCore/AppStore): the two-target shape (Kit + App) is
  proportionate at this size; revisit if the CLI (S-036) lands.
- Removing the env test hooks (`APP_FORCE_SCANNING`, `APP_SEARCH`,
  `APP_SORT`): they are the template's snapshot seam and stay.

## Top recommendation

Do the stable-id selection refactor now (candidate 1, Strong), as one
behavior-preserving commit, before M3 adds update state to the same
models. Everything else stays as scheduled.
