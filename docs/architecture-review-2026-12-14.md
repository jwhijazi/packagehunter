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
  proportionate at this size; revisit if the CLI (S-038) lands.
- Removing the env test hooks (`APP_FORCE_SCANNING`, `APP_SEARCH`,
  `APP_SORT`): they are the template's snapshot seam and stay.

## Top recommendation

Do the stable-id selection refactor now (candidate 1, Strong), as one
behavior-preserving commit, before M3 adds update state to the same
models. Everything else stays as scheduled.

---

# M4 check-in addendum — 2026-12-14

Survey: 3,017 lines. `ContentView.swift` grew to 506 lines and
`Models.swift` to 578; both are the top hot spots by churn (16–17
commits each). The `ManagerCommands` seam earned its place (real
`Process` runner + recording fakes, deletion test passed by M4's
update/remove flows).

## Split ContentView into list and detail files  [Strong]

Files: `Sources/PackageHunter/ContentView.swift` (506 lines)
Signal: file approaching the 600-line trigger; the next feature
(Homebrew actions) lands in the detail pane.
Problem: sidebar, list, rows, detail, and the dependency tree share
one file; every M3/M4 detail feature widened it.
Proposal: move `AppDetail` + `DependencyRow` + its dialog helpers to
`DetailView.swift`. No interface changes.
Benefits: locality — detail features touch one file; the list file
stays the size of its job.
Proof of same behavior: unit tests, self-test, full snapshot set
before/after.
Plan: one mechanical commit.

## Split AppModel operations out of Models.swift  [Worth exploring]

Files: `Sources/PackageHunter/Models.swift` (578 lines)
Signal: approaching the trigger; scan, check, update, and remove
orchestration all live on one `@MainActor` type.
Problem: each new manager feature adds another operation + state
cluster to the same type.
Proposal: extract scan/update/remove orchestration into small
operator structs taking the model container, when the next operation
(M5) would push past ~650 lines.
Benefits: locality per operation; nothing changes for callers.
Proof of same behavior: self-test + snapshots per move.
Plan: defer; do it as part of S-031 if Models crosses 650.

## Generalize manager commands beyond npm  [Worth exploring]

Files: `Sources/PackageHunterKit/ManagerCommands.swift`
Signal: before a big feature (Homebrew, S-030) — "what change makes
this feature easy?"
Problem: command building and executable resolution are npm-shaped
(`resolveNPM`, `npmUpdate`, `npmRemove`).
Proposal: when brew lands, add a per-kind planning shape beside the
npm one rather than renaming everything up front; rename only if a
third manager appears.
Benefits: leverage without a speculative abstraction.
Proof of same behavior: Kit unit tests per manager.
Plan: design inside S-030/S-031.

## Top recommendation (M4)

Split `ContentView` now (Strong, mechanical). Defer the AppModel
split until M5 forces it; design the brew manager planning inside
S-030 rather than abstracting ahead of a second manager.

---

# M5 check-in addendum — 2026-12-14

Survey: 3,017 lines. `Models.swift` reached 672 lines, crossing the
650-line trigger deferred to above; `ContentView.swift` is now 237
after its split. The npm-only command planning generalised cleanly
to brew (per-kind builders + resolvers in `ManagerCommands`), which
validates deferring the abstraction until the second manager existed.

## Split AppModel operations into AppOperations.swift  [Strong]

Files: `Sources/PackageHunter/Models.swift` (672 lines),
new `Sources/PackageHunter/AppOperations.swift`
Signal: the deferred trigger above fired during M5.
Problem: scan, check, update, Used By, and remove orchestration all
lived on the one `@MainActor` type; every M3–M5 feature widened it.
Proposal: move the maintenance operations (update checks, Used By,
update, removal — about 280 lines) into an `extension AppModel` in
its own file. Stored state stays in the main declaration; the four
task handles drop `private` so the extension file can reach them.
Benefits: locality — maintainer features touch one file; the model
file returns to store + scanning + filtering (~390 lines).
Proof of same behavior: 23 unit tests, 40 self-test checks, full
snapshot set before/after (identical output).
Plan: one mechanical commit.

## Next candidates (not now)

- `Scanner.swift` (449 lines) stays whole: cohesive, deletion test
  passes.
- A third manager (Swift packages, S-034) is the trigger to
  generalize `ManagerCommands` naming; two managers still read fine
  as explicit npm/brew builders.

## Top recommendation (M5)

Do the AppOperations split now (Strong, mechanical), then proceed
to S-033 Update All on the tidier model.
