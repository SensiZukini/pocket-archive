"""data-validation: invariants over the published data. Exits 1 if a hard rule fails."""
from __future__ import annotations
import argparse, json, os, sys
from .common import connect, job_run, log, setup_required_exit, db_url

CHECKS = [
  ("hard", "no physical rows in digital series",
   "select count(*) from catalog_sets s join catalog_series r on r.id = s.series_id where s.is_physical and not r.is_physical"),
  ("hard", "no reader-visible card in a digital set",
   "select count(*) from catalog_cards c join catalog_sets s on s.id=c.set_id where c.is_physical and not s.is_physical"),
  ("hard", "no negative prices", "select count(*) from price_observations where amount_minor < 0"),
  ("hard", "observation retrieved after provider update (clock sanity, 1 day slack)",
   "select count(*) from price_observations where source_updated_at > retrieved_at + interval '1 day'"),
  ("hard", "variants reference existing cards", "select count(*) from card_variants v left join catalog_cards c on c.id=v.card_id where c.id is null"),
  ("hard", "no stale job locks older than 6h", "select count(*) from job_locks where expires_at < now() - interval '6 hours'"),
  ("soft", "physical cards without a verified image", "select count(*) from catalog_cards where is_physical and archived_at is null and image_status <> 'ok'"),
  ("soft", "series awaiting classification", "select count(*) from catalog_series where policy_status = 'needs_review'"),
  ("soft", "sale records (empty until a sales feed is authorised)", "select count(*) from sale_records"),
]

def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__); ap.add_argument("--dry-run", action="store_true")
    a = ap.parse_args(argv)
    if not db_url():
        setup_required_exit("data-validation", "SUPABASE_DB_URL secret is not configured")
    conn = connect()
    failed_hard = []
    with job_run(conn, "data-validation", "database", "all", a.dry_run) as run:
        if run is None: return
        lines = ["| Severity | Check | Count |", "|---|---|---|"]
        for sev, name, sql in CHECKS:
            with conn.cursor() as cur:
                cur.execute(sql); n = cur.fetchone()[0]
            run.attempted += 1
            if sev == "hard" and n: failed_hard.append(name); run.failed += 1
            lines.append(f"| {sev} | {name} | {n} |"); run.checkpoint[name] = n
        print("\n".join(lines))
        if os.environ.get("GITHUB_STEP_SUMMARY"):
            open(os.environ["GITHUB_STEP_SUMMARY"], "a").write("\n".join(lines) + "\n")
    if failed_hard:
        log("hard validation failures", checks=", ".join(failed_hard)); sys.exit(1)

if __name__ == "__main__":
    main()
