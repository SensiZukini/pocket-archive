---
name: Pocket Archive
description: A colorful pocket companion for physical Pokémon card collectors. Card art leads; color marks meaning.
tokens: PocketArchive/Sources/Theme.swift
colors:
  bg:         { light: "#F4F5FB", dark: "#12132B" }
  panel:      { light: "#FFFFFF", dark: "#1C1E3D" }
  deep:       { light: "#E8EAF6", dark: "#0B0C1F" }
  border:     { light: "#D8DBEE", dark: "#2D3058" }
  selected:   { light: "#DCE1FF", dark: "#363A7C" }
  text:       { light: "#15173A", dark: "#F4F5FF" }
  secondary:  { light: "#575C88", dark: "#A4A9D3" }
  green:      { light: "#0E9F74", dark: "#34D8A6" }   # owned / positive / verified
  blue:       { light: "#2F5BEA", dark: "#6E92FF" }   # informational / fallback source
  coral:      { light: "#D9473A", dark: "#FF7A6B" }   # warning / missing / destructive
palettes:      # accent + accent2, chosen in Settings → Appearance
  cobalt:    ["#3159F0 / #5B82FF", "coral"]
  coral:     ["#E5533F / #FF7A63", "mint"]
  mint:      ["#0E9F74 / #3EE0AE", "cobalt"]
  sunflower: ["#D99A00 / #FFCB3D", "violet"]
  violet:    ["#7447E8 / #A483FF", "sunflower"]
---

# Pocket Archive design system

This file is the source of truth. Every value here exists as a token or component in
`PocketArchive/Sources/Theme.swift`; change both together.

## Direction

**Colorful pocket companion.** It was picked from three studies (see `docs/DESIGN_STUDIES.md`).
The app's job is to show cards and answer collector questions quickly: do I own it, which version,
what is it worth, where is it. Color carries meaning. It is never decoration:

- **Accent** (palette-driven): primary actions, the selected tab, the scan button, links.
- **Green**: owned, verified, positive change.
- **Coral**: missing, unresolved, warnings, destructive actions.
- **Blue**: informational, such as a fallback image source or "setup required".
- Neutrals (indigo-tinted) for everything else. Card fronts always sit on neutral surfaces.

The old look (charcoal plus one yellow) was treated as an anti-reference rather than polished.

## Typography

System font (SF Pro / Hiragino for Japanese). A fixed scale, used with weight to set hierarchy:

| Role | Size | Weight |
|---|---|---|
| Screen title (tab roots) | 30 | heavy |
| Detail title | 26–28 | heavy |
| Section heading | 17–18 | bold |
| Row title | 15 | semibold/bold |
| Body | 14–15 | regular |
| Meta / caption | 12–13 | regular |
| Micro label (badges) | 10–11 | heavy, tracked |

Rules: nothing under 11 pt; numbers use `monospacedDigit()`; Japanese names never truncate to
one line when they are the subject of the screen.

## Spacing and grid

- 4-pt base. Screen padding 16. Stack spacing 12–18 between sections, 6–10 inside a group.
- Card grids are adaptive: minimum 150 pt per tile (118 in Compact density).
- Card art keeps the physical ratio of **63 : 88**. It is never cropped and never stretched.

## Surfaces

`bg` → `panel` (raised content) → `deep` (inset controls such as fields and segmented controls).
Radius: 20 for large panels, 14–16 for rows and buttons, 10–12 for chips. Panels get a 1-pt `border`.
Not everything is a panel. Lists of facts use plain rows, and tab roots open with a large title rather than a boxed header.

## Components

- **Primary button**: accent fill, `onAccent` label, 50 pt high.
- **Secondary button**: `deep` fill with a border.
- **Segmented**: `deep` track; the selected item uses `selected`.
- **SearchField**: `deep`, 50 pt, with a clear button.
- **CardImage**: shows the exact printing via `ImageResolver` (TCGdex, then a byte-validated
  fallback for the same set, number and name). Otherwise an honest placeholder that says why.
  Provenance is printed under the large image.
- **Variant table**: rows of Edition | Finish | Distribution | Owned | Price | Add. Only
  combinations the catalog lists. When the image is the base printing, the row is labelled
  "Base-printing image; finish not shown".
- **EmptyState**: icon, title and one sentence that says what to do next. Never fake counts.
- **ErrorBanner**: coral title, the real message, and Try again.
- **Bottom bar**: six tabs (Explore, Collection, Scan, Artists, Lists, Profile). Scan is a raised
  accent button in the middle. Profile shows the avatar.

## Theme and accent behavior

Appearance: System / Light / Dark. Palette: five accent pairs. **Colorful** mode tints heroes and
tiles; **Subtle** mode flattens them to neutrals. **Compact** density shrinks grids. Settings are
stored per account and update live through the observable `ThemeStore`.

## Icons

SF Symbols, semibold, 17–22 pt in rows, tinted by role color. No emoji in the UI chrome.

## Motion

Ease-out, 0.18 s, used only for state changes (segment selection, tray insertions). It is turned
off entirely by Reduce Motion (app setting or system). Nothing animates over card art or the
camera preview.

## Charts

Swift Charts. A line for market quotes, with a range picker (1M, 3M, 6M, 1Y, All). Points are
plotted only where an observation exists, and gaps stay gaps. The empty state says that history
starts when the app (or the backend) first records a quote. The source and the last-updated time
sit under every chart.

## Scanner states

Tray chips: **Pending** (spinner), **Matched** (green check), **Needs review** (accent),
**Failed** (coral). The correction sheet shows the current guess, at most two alternatives with
their evidence, and Search manually. Finish status is **Verified**, **Predicted (with evidence)**
or **Unresolved: tilt the card**. Confidence numbers are never shown as probabilities.

## Empty, loading and error patterns

Loading uses a centered `ProgressView`. Empty uses `EmptyState` with a next step. Error uses
`ErrorBanner` with the real message. Missing data is labelled as missing ("No price for this
variant"). It is never zero and never borrowed from another variant.
