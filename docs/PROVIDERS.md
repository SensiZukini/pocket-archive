# Provider capability matrix

| Capability | Source | Status | Notes |
|---|---|---|---|
| English catalog (series, sets, cards) | TCGdex v2 `/en` | **Live** | Open data. 21,439 physical cards; 2,480 TCG Pocket cards excluded by series `tcgp`. |
| Japanese catalog | TCGdex v2 `/ja` | **Live** | 13,361 cards across 204 sets, all physical. |
| Card images, English | TCGdex assets; pokemon-tcg-data (images.pokemontcg.io) | **Live, 96.5%** | 20,680 of 21,439 physical cards have a byte-validated image: 19,806 TCGdex, 66 TCGdex files the API omits, 808 identity-matched fallbacks. 759 unresolved (27 of them only on Scrydex, a host not yet permitted), each listed with its cause in `docs/reports/image_unresolved_en.csv`. Pipeline and terms: `docs/IMAGES.md`. |
| Card images, Japanese | TCGdex assets; official site as reference link | **Partial, 56.8%** | 7,583 of 13,361 have a byte-validated image (4,010 listed by TCGdex, 3,573 TCGdex files the API omits). 5,778 unresolved: no permitted source (`image_unresolved_ja.csv`). 9,745 cards link to their official pokemon-card.com page (link only; the site does not permit image reuse). |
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
