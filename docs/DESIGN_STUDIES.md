# Design studies and critique

## Three studies, same real content
![studies](design/design-studies.png)

Source: `docs/design/studies.html` (static mock-ups rendered with Chromium). Every study uses the same
data: Base Set Charizard with its four catalog variants (a TCGplayer market price exists only for
Unlimited holo as of 2026-12-15), real catalog illustrator names, and a scan tray with a Base Set
Blastoise correction whose alternatives come from the catalog.

| Criterion | A: Editorial art archive | B: Colorful pocket companion | C: Refined binder studio |
|---|---|---|---|
| Readability | Good. The serif suits headlines but is slow to scan in dense tables | **Best.** System sans with a clear hierarchy | Weak. Low-contrast table text on dark leather (visible in the study) |
| Originality | Distinct, but close to museum/editorial templates | Distinct. Indigo neutrals plus palette roles; not a TCG-brand clone | Distinct, but feels like a luxury template |
| Card-art emphasis | Strong. Cream frames the art | Strong. Neutral panels; color stays out of the art | Strong in dark, but the gold frame competes with holo cards |
| Navigation | Unchanged | Unchanged. The raised accent Scan button helps find it | Unchanged |
| Information density | Low (generous margins) | **Balanced.** Compact rows, tables legible | High, but muddy |
| Bilingual text | Serif Japanese fallback is uneven | **System Hiragino.** Consistent | OK |
| Accessibility | Good contrast | **Good contrast, light and dark.** Role colors also carry text labels | Fails contrast in secondary text |
| Implementation consistency | Needs custom fonts | **Uses system fonts and existing tokens** | Needs custom textures |

**Chosen: B**, because it reads best in the places that matter (variant tables, scanner states),
works in light and dark, and keeps card art on neutral surfaces. The user-selectable palettes
give the "colorful" brief without letting color stand in for hierarchy. A and C stay here as review
artifacts and do not ship.

## Before and after
The "before" screenshots come from release `screens-1` (version 1). The "after" screenshots come
from the simulator run for this revision (release `screens-*`), on an iPhone 16 simulator with the
same live catalog data. See `docs/design/before-after.png`.

![before-after](design/before-after.png)

## Critique of the running app (from the simulator screenshots)
Passes 1 and 2 used screens-4 and screens-5 (CI). These are the issues found:

| # | Issue in the screenshot | Status |
|---|---|---|
| 1 | Artists showed `"Big Mama" Tagawa"Big Mama" Tagawa` as a second entry, under a `"` section header | **Fixed**: quotes act as separators and doubled names are dropped. Non-letters group under `#` |
| 2 | Settings and card-detail taps in the tour landed on the bottom bar (the target was off-screen) | **Fixed**: stable identifiers (`row-Settings`, `card-tile`) plus a scroll first |
| 3 | Fixed point sizes ignored Dynamic Type (found by the SwiftUI checklist from ui-ux-pro-max) | **Fixed**: `Font.pa`, scaled and capped |
| 4 | The card header showed the set **id** (`bw9`) when the card was opened from search | **Fixed**: uses the set name once details load |
| 5 | Pushed screens hid the navigation bar (no back button) | **Fixed**: inline titles; only tab roots hide the bar |
| 6 | Explore's hero takes about 20 % of the first screen | Kept: it is the only branded moment and the search sits right under it. Utility screens have no hero |
| 7 | Scan home uses the hero wash too | Logged: it may be calmer as a flat panel; not changed in this pass |
| 8 | Deep link `pocketarchive://card/...` did not open the card in the UI test | **Unverified**: the handler is in the code, but the simulator screenshot showed Explore. Not claimed as working |

Mobile states are covered: populated (set grid, search results, card detail), empty (Collection, Lists,
Profile on a fresh install), error/missing (cards with "No image source yet", variants with "No price").
