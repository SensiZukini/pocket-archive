# Curated content

Everything here is data the app ships in `PocketArchive/Resources/`, rebuilt with
`cd sync && python -m pa_sync curated --cardcorpus <dataset>/v1`. Hand-reviewed records live in `data/curation/`.
Only records marked verified are shown. Nothing is inferred from similar names, and coverage is partial on purpose:
the app says so where it matters ("Cameo coverage is incomplete", "Only verified groups are listed").

## Sources and their limits

| file | what | source | review |
|---|---|---|---|
| `artwork_index.json` | which printings share one painting (Unique Artwork binders, artwork wishlist targets) | CardCorpus `artwork` ids (CC BY 4.0) crosswalked to TCGdex ids | Exact CardCorpus ids only; any card without one is its own artwork |
| `printings.json` | documented variants per card (Every Printing binders) | TCGdex `variants_detailed` from the image-state cache | No variants are created; cards with no offline record get one pocket |
| `connecting_art.json` | cards printed as one picture split over several cards | CardCorpus `pieces` field | `verified-source`; LEGEND halves arranged in reading order, preview rotated 90° |
| `cameos.json` | Pokémon appearing in another card's artwork | `data/curation/cameos.json` | Visual review of the full card image, one record per species per card, with a highlight box |
| `curated_names.json` | English names for Japanese cards | reviewed mappings (CardCorpus English names for the same card id, Pokédex species names) | Display only; ids, keys and images unchanged |
| `catalog_corrections.json` | reviewed fixes to catalog names/numbers | `data/curation/catalog_corrections.json` | Shown with a "Corrected" disclosure |
| `set_assets.json` | series/set logos and symbols by set id and language | TCGdex logos/symbols, else the CardCorpus set record (only when the whole set maps to one CardCorpus set) | Fallbacks are recorded separately; see `docs/reports/logo_assets.md` |
| `artist_reps.json` | artist thumbnails | one credited card per canonical artist; the app crops its artwork window deterministically | Labelled "a crop of one card credited to …", never presented as a photo or scan |

## Verified connecting art (19 groups)

| id | title | language | cards | evidence |
|---|---|---|---|---|
| `pieces-en-30th-c-019` | Darkrai & Cresselia LEGEND | EN | en/30th-c-019, en/30th-c-020 | CardCorpus `pieces` (legend, reading order) on english/30th-celebration |
| `pieces-en-hgss1-111` | Ho-Oh LEGEND | EN | en/hgss1-111, en/hgss1-112 | CardCorpus `pieces` (legend, reading order) on english/heartgold-soulsilver |
| `pieces-en-hgss1-113` | Lugia LEGEND | EN | en/hgss1-113, en/hgss1-114 | CardCorpus `pieces` (legend, reading order) on english/heartgold-soulsilver |
| `pieces-en-hgss2-90` | Entei & Raikou LEGEND | EN | en/hgss2-90, en/hgss2-91 | CardCorpus `pieces` (legend, reading order) on english/unleashed |
| `pieces-en-hgss2-92` | Raikou & Suicune LEGEND | EN | en/hgss2-92, en/hgss2-93 | CardCorpus `pieces` (legend, reading order) on english/unleashed |
| `pieces-en-hgss2-94` | Suicune & Entei LEGEND | EN | en/hgss2-94, en/hgss2-95 | CardCorpus `pieces` (legend, reading order) on english/unleashed |
| `pieces-en-hgss3-87` | Kyogre & Groudon LEGEND | EN | en/hgss3-87, en/hgss3-88 | CardCorpus `pieces` (legend, reading order) on english/undaunted |
| `pieces-en-hgss3-89` | Rayquaza & Deoxys LEGEND | EN | en/hgss3-89, en/hgss3-90 | CardCorpus `pieces` (legend, reading order) on english/undaunted |
| `pieces-en-hgss4-101` | Palkia & Dialga LEGEND | EN | en/hgss4-101, en/hgss4-102 | CardCorpus `pieces` (legend, reading order) on english/triumphant |
| `pieces-en-hgss4-99` | Darkrai & Cresselia LEGEND | EN | en/hgss4-99, en/hgss4-100 | CardCorpus `pieces` (legend, reading order) on english/triumphant |
| `pieces-en-swshp-SWSH139` | Pikachu V-UNION | EN | en/swshp-SWSH139, en/swshp-SWSH140, en/swshp-SWSH141, en/swshp-SWSH142 | CardCorpus `pieces` (v_union, reading order) on english/swsh-black-star-promos |
| `pieces-en-swshp-SWSH155` | Greninja V-UNION | EN | en/swshp-SWSH155, en/swshp-SWSH156, en/swshp-SWSH157, en/swshp-SWSH158 | CardCorpus `pieces` (v_union, reading order) on english/swsh-black-star-promos |
| `pieces-en-swshp-SWSH159` | Mewtwo V-UNION | EN | en/swshp-SWSH159, en/swshp-SWSH160, en/swshp-SWSH161, en/swshp-SWSH162 | CardCorpus `pieces` (v_union, reading order) on english/swsh-black-star-promos |
| `pieces-en-swshp-SWSH163` | Zacian V-UNION | EN | en/swshp-SWSH163, en/swshp-SWSH164, en/swshp-SWSH165, en/swshp-SWSH166 | CardCorpus `pieces` (v_union, reading order) on english/swsh-black-star-promos |
| `pieces-en-swshp-SWSH215` | Morpeko V-UNION | EN | en/swshp-SWSH215, en/swshp-SWSH216, en/swshp-SWSH217, en/swshp-SWSH218 | CardCorpus `pieces` (v_union, reading order) on english/swsh-black-star-promos |
| `pieces-en-swshp-SWSH287` | Morpeko V-UNION | EN | en/swshp-SWSH287, en/swshp-SWSH288, en/swshp-SWSH289, en/swshp-SWSH290 | CardCorpus `pieces` (v_union, reading order) on english/swsh-black-star-promos |
| `pieces-ja-M6a-151` | Darkrai & Cresselia LEGEND | JA | ja/M6a-151, ja/M6a-152 | CardCorpus `pieces` (legend, reading order) on japanese/30th-celebration |
| `pieces-ja-S8b-056` | Morpeko V-UNION | JA | ja/S8b-056, ja/S8b-057, ja/S8b-058, ja/S8b-059 | CardCorpus `pieces` (v_union, reading order) on japanese/vmax-climax |
| `pieces-ja-S8b-226` | Morpeko V-UNION | JA | ja/S8b-226, ja/S8b-227, ja/S8b-228, ja/S8b-229 | CardCorpus `pieces` (v_union, reading order) on japanese/vmax-climax |

## Verified cameos (9 records)

| card | Pokémon | evidence | status | reviewed |
|---|---|---|---|---|
| `en/sv01-239` | Eevee (#133) | Eevee stands behind Penny (ears, face and ruff visible). Reviewed from the full card image. | verified | 2026-12-16 (visual review) |
| `en/sv01-251` | Pikachu (#25) | Pikachu in the upper-right window. Reviewed from the full card image. | verified | 2026-12-16 (visual review) |
| `en/sv02-269` | Pikachu (#25) | Pikachu on the left beside the desserts. Reviewed from the full card image. | verified | 2026-12-16 (visual review) |
| `en/sv02-269` | Eevee (#133) | Eevee at the bottom, in front of the fruit. Reviewed from the full card image. | verified | 2026-12-16 (visual review) |
| `en/sv02-270` | Jigglypuff (#39) | Jigglypuff at the sink on the right. Reviewed from the full card image. | verified | 2026-12-16 (visual review) |
| `en/sv05-211` | Gengar (#94) | Gengar grinning at the bottom of the scene. Reviewed from the full card image. | verified | 2026-12-16 (visual review) |
| `en/sv06-219` | Magikarp (#129) | Magikarp in the river on the left. Reviewed from the full card image. | verified | 2026-12-16 (visual review) |
| `en/sv06-218` | Pikachu (#25) | Pikachu at the left edge of the festival. Reviewed from the full card image. | verified | 2026-12-16 (visual review) |
| `en/sv08-246` | Altaria (#334) | Altaria (blue head, cotton wings) in the upper left. Reviewed from the full card image. | verified | 2026-12-16 (visual review) |

The Cameo cards button appears on a Pokédex page only when at least one verified record exists for that species in
the selected language scope. People can suggest a missing cameo from that page (opens a prefilled GitHub issue; nothing
is published automatically).

## Not done / open
- Cameo coverage is a reviewed starter set, not a census. Japanese-print cameo records were not yet reviewed.
- Connecting art covers CardCorpus `pieces` groups only; narrative "story" sets are deliberately excluded.
- Logo fallbacks and gaps: `docs/reports/logo_assets.md`.

