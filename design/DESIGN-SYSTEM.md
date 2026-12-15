# Design system

Tokens in code, this page says which to use when. The app keeps Apple's
look; only the accent is ours. New token files (Surfaces, Radius,
Motion…) are added when a feature first needs them, with a section here.

## Theme.swift — accent

- `Theme.all`: the accent choices in Settings > Appearance (System plus
  named colors). `ThemeStore.defaultID` is `"system"`: the app follows
  the accent the person set for their Mac, per Apple guidance.
- `ThemeStore.brand`: PackageHunter teal (the app icon's hue). Shows
  only while the Mac's accent is Multicolor; any chosen Mac accent
  wins, as do the Settings picker choices.
- `.tint`: apply at every scene root via `.themed()`.
- `Palette.accent`: symbols and fills on system surfaces.
- `Palette.accentText`: accent-colored text (deep shade in light mode,
  light shade in dark mode). Use for "Update Available", "Core", star.
- `Palette.onAccent`: text/symbols on an accent fill. Never fixed white.

## Radius.swift — corner radii

- `Radius.sm` (8): controls and chips. `Radius.md` (12): cards and
  previews. Larger radii arrive with the surfaces that need them;
  inner corners stay concentric (inner = outer − inset).

## Motion.swift — animation

- `Motion.quick`: short feedback animations (label swaps like Copy →
  Copied). Every animation goes through here; callers pass
  `reduceMotion ? nil : Motion.quick` so Reduce Motion disables them
  everywhere at once.

## Grid.swift — spacing and layout probes

- `Space`: the 4 pt spacing scale (`xs` 4 … `section` 32, `margin` 20).
  Every padding, spacing, and size in views comes from here; the grid
  lint (`tools/grid-lint.sh`) fails off-grid numbers.
- `.gridArea(name)` marks a page/card; `.gridProbe(name, area:edge:)`
  marks rows that must share an edge. Snapshot mode writes layout JSON
  checked by `tools/check-layout.swift`.

## Rules

- Never hard-code a hex color in a view. Use `.tint` or `Palette`.
- Accent-colored text always goes through `Palette.accentText`;
  meaning never rests on color alone — pair it with a word or symbol
  ("Update Available", shield + "Core").
- Never redefine or copy a semantic color (`.separator` as text, a
  label color as a fill); system colors change per release.
- Text stays system styles (`.primary`, `.secondary`, `.caption`);
  no fixed grays or white for text. Body font is the system font.
- Window chrome (title bar, toolbar, sidebar, menus, sheets) stays
  system. Liquid Glass belongs to floating controls only, never content.
- Buttons use system styles (`.borderedProminent` for the one primary
  action, `.borderless` for row icon buttons, plain with tooltip for
  labeled form actions). Destructive actions are labeled in words
  ("Remove…", "Remove Package") — never icon-only.
- One accent hue per screen state; brand teal appears in the icon and
  accent picker, sparingly elsewhere.
- Windows open calm: `.noInitialFocus()` and `.fitsContent()` from
  `UI/WindowBehavior.swift` on every window and sheet.
- Search fields and switchers do not animate results; speed wins.
- Hover never moves a selection; only a click or a key does.
