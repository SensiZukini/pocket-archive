"""asset-audit: byte-validate card images (rolling, budgeted) and record results; never hides cards."""
from __future__ import annotations
import argparse, json, os
from concurrent.futures import ThreadPoolExecutor
from .common import Budget, connect, job_run, log, set_health, setup_required_exit, db_url
from .images import validate_image, tcgdex_url

def url_for(base: str, source: str) -> str:
    return tcgdex_url(base) if source in ("tcgdex", "tcgdex-cdn") else base

def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--limit", type=int, default=int(os.environ.get("PA_MAX_IMAGES", 3000)))
    ap.add_argument("--recheck-days", type=int, default=30)
    ap.add_argument("--max-seconds", type=int, default=int(os.environ.get("PA_MAX_SECONDS", 3000)))
    ap.add_argument("--dry-run", action="store_true")
    a = ap.parse_args(argv)
    if not db_url():
        setup_required_exit("asset-audit", "SUPABASE_DB_URL secret is not configured")
    conn = connect()
    with job_run(conn, "asset-audit", "images", f"limit {a.limit}", a.dry_run) as run:
        if run is None: return
        with conn.cursor() as cur:
            cur.execute("""select c.id, c.image_base, c.image_source from catalog_cards c
                           left join image_audit ia on ia.card_id = c.id and ia.url = case when c.image_source in ('tcgdex','tcgdex-cdn') and c.image_base !~ '[.](png|webp|jpe?g|avif)$' then c.image_base || '/high.png' else c.image_base end
                           where c.is_physical and c.archived_at is null and c.image_base is not null
                             and (ia.checked_at is null or ia.checked_at < now() - make_interval(days => %s) or c.image_status = 'unverified')
                           order by (c.image_status = 'unverified') desc, ia.checked_at nulls first limit %s""", (a.recheck_days, a.limit))
            todo = cur.fetchall()
        budget = Budget(len(todo) * 3 + 10, a.max_seconds)
        with ThreadPoolExecutor(6) as ex:
            results = list(ex.map(lambda r: (r[0], validate_image(url_for(r[1], r[2]), budget)), todo))
        with conn.cursor() as cur:
            for cid, v in results:
                run.attempted += 1
                ok = v["status"] == "ok"
                if not ok: run.failed += 1
                cur.execute("""insert into image_audit (card_id, url, status, http_status, content_type, bytes, width, height, sha256, failure, checked_at)
                               values (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,now()) on conflict (card_id, url) do update set status=excluded.status,
                               http_status=excluded.http_status, content_type=excluded.content_type, bytes=excluded.bytes, width=excluded.width,
                               height=excluded.height, sha256=excluded.sha256, failure=excluded.failure, checked_at=now()""",
                            (cid, v["url"], v["status"], v["http_status"], v["content_type"], v["bytes"], v["width"], v["height"], v["sha256"], v["failure"]))
                cur.execute("update catalog_cards set image_status=%s, image_note=case when %s then image_note else %s end where id=%s",
                            ("ok" if ok else "failed", ok, v["failure"], cid))
                run.updated += 1
            # duplicate-bytes check: the same image used by different card names is suspicious (wrong art)
            cur.execute("""select sha256, array_agg(distinct c.name) from image_audit ia join catalog_cards c on c.id = ia.card_id
                           where ia.status='ok' and sha256 is not null group by sha256 having count(distinct c.name) > 1 limit 50""")
            dups = cur.fetchall()
            run.checkpoint["duplicate_image_groups"] = [{"sha256": d[0], "names": d[1]} for d in dups]
        if a.dry_run: conn.rollback()
        else: conn.commit()
        set_health(conn, "image-audit", "partial" if run.failed else "ok", f"{run.attempted} checked, {run.failed} failed", success=True, every="1 day")
        conn.commit()

if __name__ == "__main__":
    main()
