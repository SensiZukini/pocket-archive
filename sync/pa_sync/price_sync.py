"""price-sync: TCGdex per-variant TCGplayer/Cardmarket aggregates -> price_observations + daily snapshots.

Idempotent: an observation is unique on (variant, provider, quote, context, source_updated_at), so re-running
the same day inserts nothing new; retrieved_at keeps the first time we saw it and last_checked_at is bumped.
Priority: cards in anyone's collection/lists (via watched_card_ids(), no user identities), then oldest-checked.
These are provider aggregate quotes, not individual sales.
"""
from __future__ import annotations
import argparse, json, os
from .common import TCGDEX, Budget, connect, get_json, job_run, log, set_health, setup_required_exit, db_url
from .variants import variants_from_card, price_points

def pick_cards(conn, limit: int) -> list[str]:
    with conn.cursor() as cur:
        cur.execute("""
          with watched as (select card_id from watched_card_ids()),
          last as (select v.card_id, max(o.last_checked_at) as checked from card_variants v
                   left join price_observations o on o.variant_id = v.id group by v.card_id)
          select c.id from catalog_cards c left join last l on l.card_id = c.id
          where c.is_physical and c.archived_at is null and c.lang = 'en'
          order by (c.id in (select card_id from watched)) desc, l.checked nulls first, c.id
          limit %s""", (limit,))
        return [r[0] for r in cur.fetchall()]

def clock_today() -> str | None:
    """Controlled test clock (acceptance test 17). Never set in scheduled workflows."""
    return os.environ.get("PA_TODAY") or None

def ingest_card(cur, card_id: str, detail: dict, run) -> int:
    inserted = 0
    today = clock_today()
    for v in variants_from_card(detail):
        vid = f"{card_id}#{v['variant_key']}"
        cur.execute("select 1 from card_variants where id=%s", (vid,))
        if not cur.fetchone():
            cur.execute("""insert into card_variants (id, card_id, variant_key, finish, edition, subtype, stamps, foil, size, source,
                             tcgplayer_product_id, cardmarket_product_id) values (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s)
                           on conflict do nothing""",
                        (vid, card_id, v["variant_key"], v["finish"], v["edition"], v["subtype"], v["stamps"], v["foil"], v["size"],
                         v["source"], v["tcgplayer_product_id"], v["cardmarket_product_id"]))
        shared = sum(1 for o in variants_from_card(detail) if o["cardmarket_product_id"] and o["cardmarket_product_id"] == v["cardmarket_product_id"]) > 1
        for p in price_points(v["pricing"]):
            if p["amount_minor"] is None or p["amount_minor"] < 0:
                run.skipped += 1; continue
            # Provider timestamps jitter by milliseconds between replicas: treat an unchanged amount whose
            # update time is within an hour of the latest stored one as the same observation.
            cur.execute("""select id, amount_minor, source_updated_at from price_observations
                           where variant_id=%s and provider=%s and quote_type=%s and condition_context='raw-nm-aggregate'
                           order by source_updated_at desc limit 1""", (vid, p["provider"], p["quote_type"]))
            last = cur.fetchone()
            if last and last[1] == p["amount_minor"]:
                cur.execute("select abs(extract(epoch from (%s::timestamptz - %s))) < 3600", (p["source_updated_at"], last[2]))
                if cur.fetchone()[0]:
                    cur.execute("update price_observations set last_checked_at=now() where id=%s", (last[0],))
                    continue
            prov = {"via": "tcgdex", "variant_source": v["source"], "shared_cardmarket_product": shared and p["provider"] == "cardmarket"}
            cur.execute("""insert into price_observations (variant_id, provider, quote_type, currency, amount_minor, source_product_id,
                             source_updated_at, provenance, retrieved_at) values (%s,%s,%s,%s,%s,%s,%s,%s,coalesce(%s::timestamptz, now()))
                           on conflict (variant_id, provider, quote_type, condition_context, source_updated_at)
                           do update set last_checked_at = now() returning (xmax = 0), id""",
                        (vid, p["provider"], p["quote_type"], p["currency"], p["amount_minor"], p["source_product_id"] or None,
                         p["source_updated_at"], json.dumps(prov), today))
            new, oid = cur.fetchone()
            if new: inserted += 1
            cur.execute("""insert into price_daily_snapshots (variant_id, provider, quote_type, day, currency, amount_minor, observation_id,
                             source_updated_at, carried_forward) values (%s,%s,%s,coalesce(%s::date, (now() at time zone 'utc')::date),%s,%s,%s,%s,false)
                           on conflict (variant_id, provider, quote_type, condition_context, day) do update set
                             amount_minor=excluded.amount_minor, observation_id=excluded.observation_id,
                             source_updated_at=excluded.source_updated_at, carried_forward=false
                           where price_daily_snapshots.source_updated_at is distinct from excluded.source_updated_at""",
                        (vid, p["provider"], p["quote_type"], today, p["currency"], p["amount_minor"], oid, p["source_updated_at"]))
    return inserted

def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--cards", default="", help="comma-separated card ids (en/base1-4) for a targeted run")
    ap.add_argument("--max-cards", type=int, default=int(os.environ.get("PA_MAX_CARDS", 2500)))
    ap.add_argument("--max-seconds", type=int, default=int(os.environ.get("PA_MAX_SECONDS", 3000)))
    ap.add_argument("--dry-run", action="store_true")
    a = ap.parse_args(argv)
    if not db_url():
        setup_required_exit("price-sync", "SUPABASE_DB_URL secret is not configured")
    conn = connect()
    budget = Budget(a.max_cards + 50, a.max_seconds)
    with job_run(conn, "price-sync", "tcgdex-pricing", a.cards or f"top {a.max_cards}", a.dry_run) as run:
        if run is None: return
        ids = [x for x in a.cards.split(",") if x] or pick_cards(conn, a.max_cards)
        new_total = 0
        for cid in ids:
            if budget.exhausted():
                run.checkpoint["stopped_at"] = cid; break
            lang, pid = cid.split("/", 1)
            run.attempted += 1
            try:
                detail = get_json(f"{TCGDEX}/{lang}/cards/{pid}", budget)
            except Exception as e:
                run.failed += 1; log("price fetch failed", card=cid, err=e); continue
            if not detail:
                run.skipped += 1; continue
            with conn.cursor() as cur:
                n = ingest_card(cur, cid, detail, run)
            new_total += n; run.updated += 1 if n else 0
            if a.dry_run: conn.rollback()
            else: conn.commit()
        run.checkpoint["new_observations"] = new_total
        set_health(conn, "tcgdex-pricing", "partial" if run.failed else "ok",
                   f"{run.attempted} cards checked, {new_total} new observations", success=True, every="1 day")
        set_health(conn, "sold-listings", "setup_required", "No authorized transaction-level sales feed configured; sale_records stays empty.")
        conn.commit()

if __name__ == "__main__":
    main()
