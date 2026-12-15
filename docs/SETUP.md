# One-time setup and runbook

The app works without any of this: it runs in **guest mode** on the device, with the live
catalog and prices from TCGdex. These steps add accounts, sync across devices, and shared
price history that keeps updating while phones are off.

You never paste secrets into chat. Secrets go only into the Supabase dashboard and
GitHub → Settings → Secrets.

## 1. Create the Supabase project
1. At supabase.com, create a project (the free tier is enough to start).
2. In SQL editor, run the files in `supabase/migrations/` in order. Or use `supabase db push` with the CLI.
3. Create the restricted job role (SQL editor). Pick a long random password; it never leaves Supabase and GitHub:
   ```sql
   alter role pa_ingest with login password '<generate-a-long-random-password>';
   ```
4. Authentication → Providers: keep Email enabled. Optionally turn off "Confirm email" while testing.

## 2. Give the scheduled jobs their one secret
GitHub repo → Settings → Secrets and variables → Actions → New repository secret:
- `SUPABASE_DB_URL` = `postgresql://pa_ingest.<project-ref>:<password>@<pooler-host>:6543/postgres`
  (Project Settings → Database → Connection string → "Transaction pooler", with the user changed to `pa_ingest`).

Without it, every job ends green with a **Setup Required** summary instead of failing.

## 3. Point the app at the project
Pick one:
- **In the app:** Profile → Settings → Account → Server, then paste the Project URL and the **anon public** key.
- **At build time:** set `PA_SUPABASE_URL` and `PA_SUPABASE_ANON_KEY` in `project.yml`, or pass them to `xcodebuild`.

Only the anon key belongs in the app. It is designed to be public, and RLS protects the data.
**Never** put the service-role key or the DB password in the app or the repo.

## 4. First run
1. Actions → **Catalog sync** → Run workflow. Try `dry_run: true` first, then a real run.
   A full run is budgeted, and it resumes from its checkpoint on the next schedule.
2. Actions → **Asset audit** (validates image bytes) → **Price sync** → **Data validation**.
3. In the app: Settings → Data status should show the published catalog version and the last price sync.

## Runbook
| Situation | What to do |
|---|---|
| A job shows "Setup Required" | Step 2 is missing, or the secret is wrong. |
| `ingestion_runs.status = skipped` | Another run held the lock. It expires after 2 h if a runner died. |
| `catalog_versions.status = partial` with `quarantined_sets` | Upstream shrank a set by more than 20 %. Check the set on TCGdex, then re-run with `sets: <id>` once it is fixed. Nothing was archived. |
| Repair one set | Catalog sync → `sets: base1,sv3pt5`. |
| A new upstream series appears | It is stored as `needs_review` and hidden. Classify it in `data/curation/series_policy.json` (physical or digital) and re-run. |
| Price source down | `source_health.tcgdex-pricing = partial/unavailable`. The last good prices stay in place with their real timestamps. |
| Roll back | Catalog changes are soft (`archived_at`). Re-running a sync after the upstream fix restores the cards. User tables are never touched by jobs. |

## Local development
```
docker run -d -e POSTGRES_PASSWORD=pgtest -p 5432:5432 postgres:16   # or any local Postgres 16
export PGURL="dbname=postgres user=postgres password=pgtest host=127.0.0.1"
pip install -r sync/requirements.txt
python supabase/tests/test_isolation.py
python -m unittest discover -s sync/tests -v
python supabase/tests/make_local_db.py pa_local
SUPABASE_DB_URL="dbname=pa_local user=postgres password=pgtest host=127.0.0.1" python -m pa_sync catalog-sync --langs en --sets base1 --details   # from sync/
```
(Docker is only a convenience for local tests. Production needs no server.)
