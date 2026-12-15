# Architecture

```
          ┌──────────────── GitHub Actions (scheduled, no server to run) ────────────────┐
          │ catalog-sync  23 */6 * * *   price-sync 41 5 * * *   asset-audit 17 3 * * *  │
          │ data-validation 7 7 * * *    history-backfill 29 6 * * 0   (+ workflow_dispatch)│
          │   python -m pa_sync <job>   secret: SUPABASE_DB_URL (pa_ingest role only)    │
          └───────────────┬───────────────────────────────────────────────┬──────────────┘
                          │ fetch (budgeted, retried)                     │ write (staged, locked)
                 TCGdex v2 API (catalog, variants, aggregate prices)      ▼
                                                     ┌──────────── Supabase ────────────┐
                                                     │ Postgres + RLS + Auth + Storage   │
                                                     │ shared: catalog_*, card_variants, │
                                                     │   price_observations, snapshots,  │
                                                     │   ingestion_runs, source_health   │
                                                     │ private (owner-only): profiles,   │
                                                     │   holdings, lists, list_entries,  │
                                                     │   binders, scan_sessions, notes   │
                                                     │ storage: user-media/<uid>/...     │
                                                     └───────────────┬──────────────────┘
                                                                     │ anon key + user JWT
      iPhone app (SwiftUI, SwiftData) ◄──────────────────────────────┘
        - works fully offline/guest; live catalog from TCGdex with an on-device cache
        - per-account local store; sync pushes/pulls the owner's rows when signed in
```

## How it works, in plain language
1. A schedule starts a GitHub-hosted job, even when every phone is off.
2. The job connects with the `SUPABASE_DB_URL` secret, as the restricted `pa_ingest` role.
   It takes a lock (`job_locks`), records an `ingestion_runs` row and reads its checkpoint.
3. It fetches catalog changes or prices within a request/time budget, with retries and backoff.
4. It validates: physical policy, set shrink guard (20 %), variant identity, image bytes
   (signature, decode, size, aspect, not blank) and price sanity.
5. Catalog data is staged (`catalog_stage`) and published in one transaction as a new
   `catalog_versions` row. Cards missing upstream are soft-archived, never deleted.
6. Prices are stored as observations with the provider's `source_updated_at` plus our own
   `retrieved_at`. Re-runs do not duplicate rows. Daily snapshots are derived from them and
   carry-forward days are flagged.
7. The app reads the shared data with the public anon key (RLS allows only physical catalog rows
   and public price tables). It reads private rows only with the signed-in user's JWT.
8. If a job fails, the last good data stays in place with its real timestamps.
   `source_health` and the Data Status screen show what is stale.

## App structure
- `App.swift`: account root, so each account gets its own SwiftData container. Six tabs.
- `Accounts.swift`: Supabase auth (Keychain), the per-account store, sync, guest import, tombstones.
- `Policy.swift`: physical-only policy, image resolver with provenance.
- `Variants.swift`: catalog variants, legacy migration (matches only when exactly one variant fits).
- `Scanner.swift`: continuous capture → queued drafts → background matching → review → idempotent commit.
- `Charts.swift`: local price recorder, portfolio snapshots, Swift Charts views with honest empty states.
- `Explore.swift`, `Extras.swift`: tab roots and collector tools.

## Privacy and security
- Private tables use `force row level security` with owner policies. The two-user test is in
  `supabase/tests/test_isolation.py` (19 checks, run in CI on every push).
- The avatar and banner are re-encoded as JPEG on the device (this strips EXIF/GPS) and uploaded
  to a private bucket path `user-media/<uid>/`. Storage policies check the folder against `auth.uid()`.
- Sign-out switches to the guest store. "Forget this device" deletes that account's local store.
- Workflows: `permissions: contents: read`. Dispatch inputs are passed through env vars (no
  script injection). Secrets are not available to pull-request runs, and no workflow runs PR code
  with secrets. Logs scrub credential-bearing URLs.
