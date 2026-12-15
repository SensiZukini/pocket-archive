# Provider capability matrix

| Capability | Source | Status | Notes |
|---|---|---|---|
| English catalog (series, sets, cards) | TCGdex v2 `/en` | **Live** | Open data. 21,439 physical cards; 2,480 TCG Pocket cards excluded by series `tcgp`. |
| Japanese catalog | TCGdex v2 `/ja` | **Live** | 13,361 cards across 204 sets, all physical. |
| Card images, English | TCGdex assets | **Live** | 19,810 cards have an image. 809 more resolved by a byte-validated fallback to images.pokemontcg.io, matched by set + number + name (`image_overrides.json`). About 820 unresolved, listed in `docs/reports/image_health_en.json`. |
| Card images, Japanese | TCGdex assets | **Partial** | 4,010 of 13,361 have an image. No licensed, verifiable fallback is configured, so 9,351 show an honest placeholder (`docs/reports/image_health_ja.json`). |
| Editions / finishes / stamps | TCGdex `variants_detailed` | **Live** | Variant rows only where the source lists them. Older cards fall back to legacy flags. |
| English market prices (USD) | TCGplayer aggregates via TCGdex | **Live** | Aggregate quotes (market, low, mid, high), per variant. They are not individual sales. |
| English market prices (EUR) | Cardmarket aggregates via TCGdex | **Live** | Trend and averages. Some variants share one Cardmarket product; this is flagged in the UI. |
| Japanese prices | none | **Unavailable** | No source in the catalog. The app links out to Japanese marketplaces (Mercari, Yahoo Auctions, Snkrdunk, Surugaya…). |
| Sold / recent-sale records | none | **Setup required** | No authorized transaction-level feed. `sale_records` stays empty, and `source_health` reports `setup_required`. |
| Historical prices before launch | none | **Unavailable** | History starts on the first recorded observation. Nothing is backfilled from guesses. |
| Pokédex species / sprites | Bundled species list + PokeAPI sprites (GitHub raw) | **Live** | |
| Auth / private data / media | Supabase | **Setup required** | See `docs/SETUP.md`. Until it is set up the app runs in guest mode on the device. |

How a provider is added: implement a job module in `sync/pa_sync/`, write observations with the
provider's own timestamp, add a `source_health` row, and document it here. Never mix aggregate
quotes and sale records in one series.
