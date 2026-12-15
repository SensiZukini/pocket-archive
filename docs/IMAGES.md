# Card images: pipeline, sources and rules

Required outcome: every cataloged physical English and Japanese card shows a real image of **that exact
printing**. This document explains how images are resolved, validated and kept healthy, and which sources
were considered. Current numbers are in `docs/reports/image_coverage.md`; every unresolved card, with its
cause, is listed in `docs/reports/image_unresolved_{en,ja}.csv`.

## One resolver, one manifest

```
TCGdex catalog ──► image-repair job ──► data/images/manifest_{lang}.jsonl   (persistent manifest, one record per printing)
                     │                  PocketArchive/Resources/image_manifest.json   (compact copy bundled in the app)
                     │                  public.image_registry   (Supabase, when configured)
                     └─ validates the exact URL the app loads (bytes, not just status codes)

App: CardImage / scanner / binder PDF ──► ImageResolver (Policy.swift) ──► CardImageURL (Catalog.swift)
```

- **URL rules** live in one place on each side: `sync/pa_sync/image_urls.py` and `CardImageURL` in
  `Catalog.swift`. Card images are `{base}/{low|high}.{png|webp|jpg}`; logos and symbols are `{base}.png`;
  a URL that already names a file is never suffixed again.
- **Manifest record** (per printing key such as `en/base1-4`): state (`ok`, `unresolved`, `suspect`), source
  and source record id, original URL, file format, whether the high-quality file exists, width, height, MIME
  type, byte size, SHA-256, perceptual hash, `match` (`exact_printing`), issue code and detail, repair
  category, last check time, first-validated time, variant keys. Images themselves are **not** stored in Git
  or on runner disks; the manifest points at the origin CDN, and `durable_url` stays empty because no
  source grants mirroring rights.
- **Resolution order:** manual correction (`data/curation/image_corrections.json`) → TCGdex image listed by
  the API → TCGdex file at the CDN path for the same language, set and number when the API omits it →
  (English only) the pokemon-tcg-data record with the same set, number and name → unresolved with a reason.
  Never another card, language, edition, a reprint, or a digital TCG Pocket card.
- **Every screen uses it:** card grids (sets, Pokémon, artists, search, lists, collection), card detail,
  binders, the scanner's candidates and tray, and the binder PDF export (this last one previously built its
  own URL; fixed).

## Variants and finishes

TCGdex supplies one image per printing (language + set + number). Editions, finishes and stamps listed in
`variants_detailed` share that image, so the app labels them **"Base-printing image; finish not shown"**.
Foil is never simulated. Quantities and prices stay per variant. The coverage report counts variants with
an exact image (the printing's only variant) separately from variants that use the shared base image.

## Validation

Each check downloads the low-quality file the grids load and checks: HTTP status, `Content-Type`,
file signature (catches HTML served as an image), full decode, minimum size, card aspect ratio (catches
square "image unavailable" graphics), fully transparent and near-uniform images. It records the SHA-256 and
a perceptual hash. Byte-identical files on different cards are marked `suspect` and are not counted as
resolved. The high-quality file is checked with a HEAD request; when it is missing the app uses the low file
instead of showing a broken image.

## Keeping it healthy (`.github/workflows/image-repair.yml`)

- Runs daily and after every catalog sync. New cards are checked first, then a rolling recheck (validated
  images every 30 days, unresolved ones every 7), so the catalog is never re-downloaded in one day.
- Resumable: state is an SQLite checkpoint in the Actions cache; if the cache is lost the job reseeds from
  the committed manifest. Rate-limited (10 requests/s), bounded concurrency, retries with backoff,
  idempotent writes.
- Outages: a timeout, 429 or 5xx never demotes a validated image. A definitive failure demotes it only on
  the second consecutive run. A run where most checks fail transiently stops without writing changes.
- New cards without a validated image raise a workflow warning and stay visible in the app with their issue.
- Reports go to the job summary and the `image-coverage` artifact. With the `publish_branch` input, a
  separate job (the only one with write access, running no network code) pushes the refreshed manifest to a
  new `bot/image-manifest-<run>` branch for review.

## Sources reviewed (December 2026)

| Source | What it has | Access / reuse terms | Used for |
|---|---|---|---|
| TCGdex API + assets (`assets.tcgdex.net`) | Catalog and images, EN and JA | Open API intended for apps; images hotlinked from its CDN | **Primary image source** (API-listed and CDN-path files) |
| TCGdex cards-database / faq / assets docs | Data model, asset URL format | Open source | URL format and asset rules |
| pokemon-tcg-data / pokemontcg.io | English catalog with image URLs | Developer API and open data | **English fallback**, only on same set + number + name |
| PTCG-database (type-null) | 24,039 JP and 21,277 EN records with official ids; scraper code (MIT) | Code is MIT; card images are linked to pokemon-card.com / pkmncards.com, not licensed | **Identity mapping only:** official card ids for JA reference links |
| pokemon-card.com (official JP database) | Official JP card pages and images from roughly 2007 onward | Site notice: reproduction of images and content without permission is refused | **Reference links only** ("Official card page"), never embedded |
| PkmnCards | EN/JP scans | Terms: "You may not scrape PkmnCards" | Not used |
| Limitless TCG | JP card images | About page: JP images come from pokemon-card.com, newer images from malie.io; no reuse license | Not used |
| Pokumon (and status tracker) | Scans from official sites, eBay and collectors | No reuse license; `robots.txt` disallows `/api/` and `/bulk/` | Not used |
| malie.io | Card data and images | `robots.txt` reserves text-and-data-mining rights | Not used |

A repository's software license does not license the card images it links to, so no image was taken from
a source without clear permission. No access restriction was bypassed and no site was bulk-downloaded.

### What this means for Japanese coverage

TCGdex has no image for a large part of the Japanese catalog. Older sets (PMCG, neo, VS, web, e-series,
PCG, ADV) are missing from the official database too, and the only other sources are collector scans without
a reuse grant. Closing that gap needs an owner decision: a licence or written permission from a source, or
collector scans contributed under a licence you hold. The pipeline already supports such a source as a
manual correction (`data/curation/image_corrections.json`) or a new resolver step; nothing else changes.
