# Acceptance tests (brief section 30)

"Fixture" tests run the real job code against a scratch Postgres built from the Supabase migrations.
They use an in-process fake TCGdex and a controlled clock (`PA_TODAY`). They are deterministic and
run in CI ("Backend tests") on every push. "Live" means a run against the real TCGdex API from this
development session against a local database, not against a production Supabase project (none is
configured yet).

| # | Test | How | Result |
|---|---|---|---|
| 1 | Manual run persists a summary | Fixture `test_01`: each run writes an `ingestion_runs` row with status and counts. Live: `catalog-sync --sets base1,A1,svp` published v1 (614 cards, 1,016 variants) | Pass (fixture + live local). A dispatch against production is blocked until Supabase is set up |
| 2 | Same input twice: no duplicates | `test_01` (catalog ×2: 5 cards, 0 dupes); `test_04` (prices: no new observation on the repeat day); live: price-sync ×3 stayed at 58 rows | Pass |
| 3 | Stop midway and resume | `test_02`: request budget stops after base1, checkpoint `resume_at=base2`, nothing archived, next run completes and resets the checkpoint | Pass |
| 4 | One provider unavailable | `test_06`: 503 for one card → run `partial`, other cards ingested, `source_health=partial`, earlier data untouched | Pass |
| 5 | `source_updated_at` not advanced by retrieval | `test_04`: day 2 with an unchanged quote → still one `source_updated_at` per series; only `last_checked_at` moves | Pass |
| 6 | Edition/finish/language price isolation | `test_05`: 1st Edition holo $9,000 vs Unlimited holo $350 stored on separate variant ids. Language is part of every card id (`en/…`, `ja/…`). Grades and deck/championship cards: there is no source for them, so nothing is stored | Pass (graded: n/a) |
| 7 | Recent sales only with real transactions | `test_06`: `sale_records` stays empty; `source_health.sold-listings=setup_required`; the app labels quotes as market aggregates | Pass |
| 8 | Charts: history, sparse, gap, none | `test_04` builds history plus a carried-forward gap day. The app's `PriceHistoryView` plots only real points and shows "Not enough history yet" below 2 points | Pass (data); UI states reviewed in screenshots |
| 9 | Collection value vs. acquisitions/unknown prices | `PortfolioSnapshot` stores priced lots / total lots. The chart shows "N of M lots priced" and never counts unpriced lots as gains | Implemented; no automated test yet |
| 10 | New physical set flows through | Fixture `test_01` adds base2 as a new set: visible in the physical counts, variants and artist index. Live: svp/me sets imported | Pass |
| 11 | Pocket stays excluded after refresh/reimport | `test_01` (two full imports): `A1-1` remains `is_physical=false`. App: unit test on the policy | Pass |
| 12 | Locked binders do not rearrange | Binders store a frozen list of pockets. Nothing changes them automatically, and every bulk rearrangement goes through Binder Change Preview | Pass (by design) |
| 13 | Shared quotes, no private leaks | Shared price tables are public-read. `watched_card_ids()` exposes card ids only. Isolation test: user B cannot read, update or delete A's rows or media | Pass (`test_isolation.py`, 19 checks) |
| 14 | No secrets in built assets or logs | The app contains only optional public URL/anon-key build settings (empty by default). Logs pass through `scrub()` (unit-tested). The repomix security check is also run over the source | Pass. Check on the IPA: `unzip -p app.ipa 'Payload/*/Info.plist'` shows empty Supabase keys |
| 15 | Quota, stale schedule, malformed payload, failed image | Budget stop (`test_02`), lock/overlap (`test_07`), malformed amount skipped (`test_06`), shrink guard (`test_03`), image byte validation (unit tests + asset-audit), stale schedules shown in Data Status via `expected_every` | Pass |
| 16 | History independent of runners and caches | All history lives in Postgres tables. Runners are stateless; the app cache is only a cache | Pass (by design) |
| 17 | Daily loop with a test clock, plus a live smoke test | `test_04`: days 12-01, 12-02, 12-04 with `PA_TODAY`; backfill marks 12-03 carried-forward; no rows before the first observation. Live smoke: price-sync against TCGdex (local DB) | Pass |

## App tests
- `PocketArchiveTests/CoreTests.swift`: variant keys match the server, migration never guesses, Pocket
  policy (PMCG stays), artist dedup, image resolver honesty, bundled image report.
- `PocketArchiveUITests/ScreenshotTour.swift`: walks all six tabs, a set grid, Finish guide, Printing explorer → family page,
  and Search → card detail. It captures screenshots (release assets `screens-*`).
- Not covered by automation: the real camera and foil detection (the simulator has no camera), and sign-in
  against a live Supabase project.
