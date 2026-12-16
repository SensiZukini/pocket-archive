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
  (English only) the pokemon-tcg-data record with the same set, number and name → **CardCorpus**, only when
  its record passes the identity rules below → otherwise `review` (candidate held for a person) or
  `unresolved` with a reason. Never another card, language, edition, stamp, a reprint, a generated image, or
  a digital TCG Pocket card. A validated image is never replaced by a candidate.

## Identity rules for candidate sources (`sync/pa_sync/cardcorpus.py`)

CardCorpus publishes a TCGdex id crosswalk. A crosswalk entry is a lead; it becomes an image only if:

- the record's language is the card's language, and the picture is of this card (not another card standing
  in) and of its standard or print-run variant (not a stamp, prerelease, jumbo or other separate printing);
- nothing contradicts TCGdex's own details (card type, National Pokédex number); a contradiction sends the
  card to review because either side can be wrong;
- and one of these corroborates the identity:
  - **N+M** printed number = catalog number, and the name matches (printed or English name);
  - **N+D** printed number matches, the name differs, and card type plus Pokédex number agree (TCGdex
    machine-translated many old Japanese names, e.g. E1-005 "奇妙な" is printed ナゾノクサ, Oddish);
  - **U+M** the set prints no collector numbers (PMCG, neo) and the name is unique in the set;
  - **U+D** no collector numbers, the name differs, and the Pokédex number is unique in the set and agrees;
  - **S+M** the catalog numbers a whole set differently from what is printed (30th Classic Collection
    prints each card's original number) and the name is unique in the set.

Unnumbered vintage cards are never matched by the catalog's synthetic ordinal alone. When the name differs,
the original catalog name is kept and the printed name is recorded with its evidence (`names` in the app
manifest; shown as "Printed name" on the card page). Which variant the picture shows is recorded: a 1st
Edition photo is labelled, and an Unlimited photo on a card with a 1st Edition run says so.

## Review and reports

Candidates that are not corroborated (`state: review`) are never displayed. They are listed with the
evidence and any conflict in **Settings › Image review (internal)**, filtered by language, era, set and
status, where a person can accept or reject with a reason. Decisions are kept on the device with their
history and export as `image_corrections.json` entries, which the job applies and never overwrites. Card
pages have a small "Report wrong image" item; reports appear in the same screen and export the same way.

## Coverage dashboard

Reports keep these states separate and never add them into one "complete" figure: exact verified image,
awaiting identity review, official reference page only, source found but permission unresolved, deferred
(rate-limited), broken URL, rejected candidate, no source located. Per-era and per-set tables are in
`docs/reports/image_coverage.md`; before/after per source in `docs/reports/image_recovery.md`; every card
without an image, with its next action, in `docs/reports/image_unresolved_{lang}.csv`.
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

- Reads the CardCorpus dataset with a sparse git checkout (metadata only, pin a dated tag with the
  `cardcorpus_ref` input). Pictures are fetched one per candidate from `img.cardcorpus.com`.
- Runs daily and after every catalog sync. New cards are checked first, then a rolling recheck (validated
  images every 30 days, unresolved ones every 7), so the catalog is never re-downloaded in one day.
- Resumable: state is an SQLite checkpoint in the Actions cache; if the cache is lost the job reseeds from
  the committed manifest. Rate-limited (10 requests/s), bounded concurrency, retries with backoff,
  idempotent writes. Pacing is per host (TCGdex 10/s, pokemontcg.io 6/s, CardCorpus 4/s); `Retry-After`
  is honoured with exponential backoff and jitter; after 5 consecutive 429/503 answers a host's circuit
  opens for 2 minutes (doubling each time) and its checks are recorded as **deferred**, never as missing.
- Outages: a timeout, 429 or 5xx never demotes a validated image. A definitive failure demotes it only on
  the second consecutive run. A run where most checks fail transiently stops without writing changes.
- New cards without a validated image raise a workflow warning and stay visible in the app with their issue.
- Reports go to the job summary and the `image-coverage` artifact. With the `publish_branch` input, a
  separate job (the only one with write access, running no network code) pushes the refreshed manifest to a
  new `bot/image-manifest-<run>` branch for review.

## Sources

The full source register (34 sources: access, tested coverage, overlap, resolution, terms, cost) is in
`docs/SOURCES.md`. Images are shown only from TCGdex, the Pokémon TCG API image host and CardCorpus, each of
which invites applications to use its image URLs. Official pages are links only.
