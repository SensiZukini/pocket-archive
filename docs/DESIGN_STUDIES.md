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

## Critique of the running app (found in the screenshots, then fixed or logged)
See the section appended after the screenshot review below.
