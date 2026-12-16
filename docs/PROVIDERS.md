# Provider capability matrix

| Capability | Source | Status | Notes |
|---|---|---|---|
| English catalog (series, sets, cards) | TCGdex v2 `/en` | **Live** | Open data. 21,439 physical cards; 2,480 TCG Pocket cards excluded by series `tcgp`. |
| Japanese catalog | TCGdex v2 `/ja` | **Live** | 13,361 cards across 204 sets, all physical. |
| Card images, English | TCGdex assets; pokemon-tcg-data (images.pokemontcg.io); CardCorpus (img.cardcorpus.com) | **Live, 21,433 of 21,439** | Byte-validated image of the exact printing: 19,806 TCGdex, 66 TCGdex files the API omits, 808 identity-matched pokemon-tcg-data fallbacks, 753 identity-checked CardCorpus pictures (Trainer Kits, McDonald's, Unown, energies, promos, 30th Classic Collection). 5 candidates await review (not shown); 1 card (mep-120) has no source. `docs/reports/image_unresolved_en.csv`; pipeline `docs/IMAGES.md`; sources `docs/SOURCES.md`. |
| Card images, Japanese | TCGdex assets; CardCorpus; official site as reference link | **Live, 13,208 of 13,361** | 4,010 listed by TCGdex, 3,573 TCGdex files the API omits, 5,625 identity-checked CardCorpus pictures (all eras PMCG to M). 152 candidates await review (not shown; mostly unnumbered neo/PMCG cards whose names repeat or differ, and special energies TCGdex types as Trainers); 1 card (neo2-057) has no picture anywhere. 1,133 mistranslated catalog names now show the printed name (original kept). |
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
