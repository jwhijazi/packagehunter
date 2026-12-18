# Fix log

Symptom, cause, fix — and the rule to carry forward.

## Hover star never appeared on list rows (2026-12-15, S-044 follow-up)

- Symptom: hovering a list row never revealed the favorite star.
- Cause: hover was tracked on the star button itself, so it only
  appeared once the cursor was already on its invisible 20pt frame;
  and plain `onHover` is unreliable inside a macOS `List` besides.
- Fix: hover is tracked on the whole row with
  `onContinuousHover` (the list-safe variant) and passed down to
  the star, with the row's `contentShape` covering the spacer.
- Rule: reveal-on-hover affordances must track hover on their
  container, never on the hidden control itself — and in lists,
  use `onContinuousHover`.

## Homebrew list showed binaries, not packages (2026-12-15, S-043)

- Symptom: the Homebrew page listed `adaparse`, `lz4c`, `lz4cat`,
  `lzcat`… — one row per bin link — with wrong "No dependencies /
  Nothing else depends on this" readings and a Remove that acted on
  a symlink's formula from a single link's view.
- Cause: the scanner treated every `/opt/homebrew/bin` symlink as a
  package and only borrowed the formula name from its Cellar target.
- Fix: the Homebrew page is built from `brew info --json=v2
  --installed` (one call): one row per formula/cask with parsed
  desc, homepage, version, and runtime dependencies; bin links fold
  into the formula's Installed Executables (grouping works from the
  filesystem alone when brew is unreachable); casks merge into their
  `.app` rows; stored per-binary rows collapse on launch.
- Rule: list what the manager installs — packages — and treat the
  commands they provide as detail, never as rows.

## First brew-backed scan hung forever (2026-12-15, S-043 follow-up)

- Symptom: Scan Now (with the new `brew info --installed` step)
  never finished; the list sat at "Scanning…" indefinitely.
- Cause: `ProcessCommandRunner` read stdout/stderr only after the
  process exited. `brew info --installed` emits ~185 KB — past the
  64 KB pipe buffer the process blocks writing, the runner blocks
  waiting for exit, and small lazy fetches had hidden the flaw.
- Fix: drain both pipes on background queues while the process runs
  and join the readers in the termination handler; regression test
  pushes 200 KB through the runner.
- Rule: any `Process` runner must drain pipes concurrently — output
  size is not bounded by what today's commands happen to print.

## Summaries missing on npm/Swift packages (2026-12-15, S-041 follow-up)

- Symptom: Homebrew apps showed summaries; npm and Swift packages
  never did, even in rows scanned after the feature shipped.
- Cause: summaries were computed only during a scan, and every row
  in an existing store predated the field — refreshCoreMarking and
  the lazy brew fetch masked it, since brew fills on selection.
- Fix: `refreshSummaries()` recomputes empty summaries from stored
  fields on launch (manifest description / README / script header),
  the same pattern as Core marking.
- Rule: any field the scanner computes must also be refreshable
  from stored fields, or existing installs silently stay empty.

## Quick-search panel empty, then stale query (2026-12-15, M11)

- Symptom: panel opened but showed "No results" for `uuid`; after
  fixing that, reopening kept the old query ("uuiduuid").
- Cause: the panel's `NSHostingView` never received `.modelContainer`,
  so its `@Query` saw zero apps; and the hosted view's `@State`
  survives the panel being hidden, so the query persisted.
- Fix: inject `modelContainer` alongside `environment(model)` when
  creating the panel hosting controller; reset the query on appear.
- Rule: every hosted SwiftUI view needs the full environment the
  main scene gets (model *and* container), and reusable panels must
  reset transient search state on appear.

## Update button shown after a successful update (2026-12-14, M4)

- Symptom: after updating `uuid` to 14.0.3, the detail pane still
  showed an "Update" button, inviting a pointless re-update.
- Cause: the button rendered for every npm app, falling back to the
  plain label "Update" whenever no update was available; and a rescan
  discarded the stored latest version, so "already current" could
  never be shown right after updating.
- Fix: the button is state-aware — "Update to <Latest Version>" (with
  a confirmation dialog naming the exact command) only when an update
  is available, a disabled "Up to Date" when checked and current, and
  absent when unchecked. `replaceAll` now preserves
  `latestVersion`/`lastCheckedAt` by path across rescans.
- Rule: an action that no longer applies must not stay on screen —
  reflect checked state in the controls, and carry user-checked facts
  across scanner rebuilds.

## Selecting npm took seconds (2026-12-14, M3 follow-up)

- Symptom: clicking the `npm` package in the list hung before the
  detail pane appeared; smaller npm packages felt fine.
- Cause: npm's stored dependency tree is 10,000–19,933 nodes (1.7 MB
  of JSON). The detail view decoded that JSON on every render (no
  cache), and every `DependencyRow` started expanded, collapsing only
  in `onAppear` — so the first frame laid out the entire tree.
- Fix: rows start expanded only at depth 0 (initial `@State` from
  depth, no `onAppear` correction), so collapsed subtrees never
  instantiate; the decoded tree is cached per instance in a
  `@Transient` property.
- Rule: never render a tree expanded-by-default beyond the top level,
  and never decode a megabyte of JSON in a view body.

## OrbStack commands showed Size on Disk 0 (2026-12-14, M1)

- Symptom: `docker`, `orb`, `orbctl` scanned with size 0 ("—") while
  other symlinked commands showed real sizes.
- Cause: the scanner resolved only one symlink hop. OrbStack chains
  links (`/usr/local/bin/docker → …/xbin/docker → docker-tools`), so
  the one-hop destination was itself a symlink, not a regular file.
- Fix: follow the destination chain (up to 10 hops, relative hops
  against each link's folder) in `FolderScanner`; a missing final
  target keeps its lexical path for broken-link classification.
- Rule: never trust one hop of a symlink — resolve the whole chain,
  and let a broken end report its target path instead of vanishing.

## Clicking a row selected nothing (2026-12-14, M1)

- Symptom: clicking any app in the list (first noticed on the npm rows)
  left the detail pane on "No Selection".
- Cause: the rewritten `AppList` used a plain `List { … }` and dropped
  the template's `selection:` binding, so rows had no selection to give.
  Seed snapshots masked it by setting `model.selection` in code.
- Fix: `List(selection: $model.selection)` with `@Bindable` in `AppList`;
  verified by an Accessibility click on a real npm row (yoinks), which
  now highlights and fills the detail pane.
- Rule: a selectable list must pass its `selection:` binding — and
  verify selection by clicking, never only by seeded state.
- Follow-up (M2): AX row clicks via System Events stopped registering
  on every build, including the known-working M1 build, which sent the
  M2 bisection down a false trail. Rule: when a click test disagrees
  with the code, retest the last known-good build before bisecting
  features; prefer real HID clicks and user confirmation over AXPress
  on SwiftUI list rows.

## Core banner contradicted the working Update button (2026-12-18, S-054)

- Symptom: a Core package showed a prominent "Update to …" button
  over a caption saying "Update it with its own manager".
- Cause: the caption predated the update slot; `canUpdate` never
  excluded Core (by design — Core may be updated, never removed),
  so the words and the button disagreed.
- Fix: `coreMessage` in the header card — "removal is disabled.
  Updates run through <manager>" for managed kinds, installer
  wording for unmanaged — and the header slot now derives from
  `canUpdate`, so a pinned outdated brew formula can never show
  a dead button.
- Rule: when a button exists, copy must describe that button;
  never let a banner forbid what the primary action does.

## Summaries showed literal `**` Markdown (2026-12-18, S-055)

- Symptom: descriptions containing `**bold**` rendered with the
  asterisks visible, and long summaries pushed the action bar
  down the card.
- Cause: the README cleaner stripped HTML, links, and leading
  markers only; npm manifest and brew `desc` were stored raw,
  and stored rows survive rescans, so ingestion fixes alone
  never reach existing installs.
- Fix: `SummaryExtractor.plainText` at every ingestion point,
  a launch cleanup in `refreshCoreMarking`, plain text in list
  and accessibility captions, and a 3-line clamp with Show more
  in the detail pane.
- Rule: clean text at the source and once in the store — a
  render-only fix leaves every other surface (list, VoiceOver,
  CLI) showing the raw input.

## Narrow panes wrapped badges and links mid-word (2026-12-18, S-059)

- Symptom: at minimum window width, title badges (S-056) broke
  text inside their capsules and the link buttons (S-057)
  wrapped mid-word; the Requires Node verdict split its version
  number across lines.
- Cause: plain HStacks compress children instead of wrapping
  them; badge/link text had no fixed size.
- Fix: badges and links use the existing FlowLayout (wrap whole
  pills/buttons), badge and verdict labels are single-line
  fixed-size, and Requires Node stacks its verdict under the
  range via ViewThatFits when narrow.
- Rule: at narrow widths, wrap whole controls or stack them —
  never let a container squeeze text mid-word.
