"""history-backfill: rebuild daily snapshots from retained observations (carry-forward between provider updates).

No external historical price source is configured, so this never invents history before the first observation:
history begins on the day Pocket Archive first retrieved a quote.
"""
from __future__ import annotations
import argparse
import os
from .common import connect, job_run, log, set_health, setup_required_exit, db_url

def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--days", type=int, default=120); ap.add_argument("--dry-run", action="store_true")
    a = ap.parse_args(argv)
    if not db_url():
        setup_required_exit("history-backfill", "SUPABASE_DB_URL secret is not configured")
    conn = connect()
    with job_run(conn, "history-backfill", "price_observations", f"{a.days} days", a.dry_run) as run:
        if run is None: return
        today = os.environ.get("PA_TODAY") or None  # controlled test clock only
        with conn.cursor() as cur:
            cur.execute("""
              with series as (
                select o.variant_id, o.provider, o.quote_type, o.condition_context, o.currency,
                       min((o.retrieved_at at time zone 'utc')::date) as first_day
                from price_observations o where o.status='valid' group by 1,2,3,4,5),
              days as (
                select s.*, d::date as day from series s,
                  generate_series(greatest(s.first_day, coalesce(%s::date, current_date) - %s), coalesce(%s::date, current_date), interval '1 day') d),
              pick as (
                select d.*, o.id as oid, o.amount_minor, o.source_updated_at,
                       row_number() over (partition by d.variant_id, d.provider, d.quote_type, d.condition_context, d.day
                                          order by o.source_updated_at desc) rn
                from days d join price_observations o on o.variant_id=d.variant_id and o.provider=d.provider
                  and o.quote_type=d.quote_type and o.condition_context=d.condition_context and o.status='valid'
                  and (o.retrieved_at at time zone 'utc')::date <= d.day)
              insert into price_daily_snapshots (variant_id, provider, quote_type, condition_context, day, currency, amount_minor,
                                                 observation_id, source_updated_at, carried_forward)
              select variant_id, provider, quote_type, condition_context, day, currency, amount_minor, oid, source_updated_at,
                     (source_updated_at at time zone 'utc')::date <> day
              from pick where rn = 1
              on conflict (variant_id, provider, quote_type, condition_context, day) do nothing""", (today, a.days, today))
            run.updated = cur.rowcount
        if a.dry_run: conn.rollback()
        else: conn.commit()
        set_health(conn, "price-history", "ok", f"{run.updated} carried-forward snapshot rows added; no pre-launch history source", success=True)
        conn.commit()

if __name__ == "__main__":
    main()
