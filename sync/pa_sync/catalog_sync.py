"""catalog-sync: TCGdex -> staged -> validated -> published catalog (one atomic transaction).

Resumable (per-set checkpoint), budgeted, locked, and never deletes: upstream removals are soft-archived,
and a set whose card count shrinks suspiciously is quarantined instead of archived.
"""
from __future__ import annotations
import argparse, hashlib, json, os, sys
from .common import (TCGDEX, Budget, HTTPError, connect, get_json, job_run, log, put_checkpoint, get_checkpoint,
                     set_health, SetupRequired, setup_required_exit, db_url)
from .policy import classify_series, load_policy
from .variants import variants_from_card

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SHRINK_LIMIT = 0.2  # quarantine a set that loses >20% of its cards in one run

def illustrator_key(name: str | None) -> str | None:
    if not name: return None
    import re, unicodedata
    s = unicodedata.normalize("NFKC", name).strip().lower()
    return re.sub(r"[\s\.\-_・·]+", " ", s).strip() or None

def load_overrides() -> dict:
    """card key -> (image base or URL, source) from the image manifest (sync/pa_sync/image_repair.py)."""
    p = os.path.join(ROOT, "PocketArchive", "Resources", "image_manifest.json")
    if not os.path.exists(p): return {}
    m = json.load(open(p))
    out = {k: (u, "tcgdex-cdn") for k, u in m.get("repair", {}).items()}
    out.update({k: (u, "pokemontcg-data" if "pokemontcg" in u else "manual") for k, u in m.get("full", {}).items()})
    return out

def fetch_stage(conn, run, langs, only_sets, budget, with_details: bool):
    """Fetch series/sets (+ card details within budget) into catalog_stage. Returns fetched sets."""
    policy = load_policy()
    fetched = []
    for lang in langs:
        series = get_json(f"{TCGDEX}/{lang}/series", budget) or []
        sets = get_json(f"{TCGDEX}/{lang}/sets", budget) or []
        series_rows = []
        for s in series:
            st, phys, note = classify_series(lang, s["id"], policy)
            series_rows.append({"id": s["id"], "name": s["name"], "logo": s.get("logo"), "status": st, "physical": phys, "note": note})
        with conn.cursor() as cur:
            cur.execute("insert into catalog_stage (run_id, lang, set_id, payload) values (%s,%s,%s,%s) on conflict do nothing",
                        (run.id, lang, "_series", json.dumps(series_rows)))
        done = set(get_checkpoint(conn, "catalog-sync", f"{lang}:sets_done", []) if not only_sets else [])
        for i, sb in enumerate(sets):
            sid = sb["id"]
            if only_sets and sid not in only_sets: continue
            if sid in done: continue
            if budget.exhausted():
                run.checkpoint[f"{lang}:resume_at"] = sid; log("budget reached; will resume", at=sid); return fetched
            run.attempted += 1
            try:
                detail = get_json(f"{TCGDEX}/{lang}/sets/{sid}", budget)
            except (HTTPError, RuntimeError, OSError) as e:
                run.failed += 1; log("set fetch failed", lang=lang, set=sid, err=e); continue
            if detail is None:
                run.failed += 1; log("set missing upstream (404)", lang=lang, set=sid); continue
            detail["_order"] = i
            if with_details:
                detail["_details"] = {}
                for c in detail.get("cards", []):
                    if budget.exhausted(): break
                    try:
                        cd = get_json(f"{TCGDEX}/{lang}/cards/{c['id']}", budget)
                        if cd: detail["_details"][c["id"]] = cd
                    except Exception as e:
                        log("card detail failed", card=c["id"], err=e)
            with conn.cursor() as cur:
                cur.execute("insert into catalog_stage (run_id, lang, set_id, payload) values (%s,%s,%s,%s) on conflict (run_id,lang,set_id) do update set payload=excluded.payload",
                            (run.id, lang, sid, json.dumps(detail)))
            fetched.append((lang, sid))
            if not only_sets:
                done.add(sid); put_checkpoint(conn, "catalog-sync", f"{lang}:sets_done", sorted(done))
            conn.commit()
        if not only_sets:  # full pass complete for this language: reset for the next cycle
            put_checkpoint(conn, "catalog-sync", f"{lang}:sets_done", []); conn.commit()
    return fetched

def publish(conn, run, dry_run: bool) -> dict:
    """Validate staged payloads and publish atomically. Returns the change report."""
    overrides = load_overrides()
    report = {"sets": 0, "cards_upserted": 0, "cards_new": 0, "cards_archived": 0, "variants": 0, "quarantined_sets": [], "digital_excluded_cards": 0}
    with conn.cursor() as cur:
        cur.execute("select lang, set_id, payload from catalog_stage where run_id=%s order by lang, set_id", (run.id,))
        staged = cur.fetchall()
        series_by_lang = {}
        for lang, sid, payload in staged:
            if sid == "_series":
                series_by_lang[lang] = {s["id"]: s for s in payload}
                for i, s in enumerate(payload):
                    cur.execute("""insert into catalog_series (id, lang, provider_id, name, logo, sort_order, is_physical, policy_status, policy_note)
                                   values (%s,%s,%s,%s,%s,%s,%s,%s,%s)
                                   on conflict (id) do update set name=excluded.name, logo=excluded.logo, sort_order=excluded.sort_order,
                                     is_physical=excluded.is_physical, policy_status=excluded.policy_status, policy_note=excluded.policy_note,
                                     last_seen_at=now(), archived_at=null""",
                                (f"{lang}:{s['id']}", lang, s["id"], s["name"], s.get("logo"), i, s["physical"], s["status"], s["note"] or None))
        for lang, sid, d in staged:
            if sid == "_series": continue
            ser = d.get("serie") or {}
            sinfo = series_by_lang.get(lang, {}).get(ser.get("id"))
            if not sinfo:
                st, phys, note = classify_series(lang, ser.get("id", ""))
                cur.execute("""insert into catalog_series (id, lang, provider_id, name, is_physical, policy_status, policy_note)
                               values (%s,%s,%s,%s,%s,%s,%s) on conflict (id) do nothing""",
                            (f"{lang}:{ser.get('id')}", lang, ser.get("id"), ser.get("name") or ser.get("id"), phys, st, note or None))
                physical = phys
            else:
                physical = sinfo["physical"]
            cards = d.get("cards") or []
            set_key = f"{lang}:{sid}"
            cc = d.get("cardCount") or {}
            coverage = "empty" if not cards else ("partial" if cc.get("official") and len(cards) < cc["official"] else "complete")
            cur.execute("""insert into catalog_sets (id, lang, series_id, provider_id, name, logo, symbol, release_date, count_total, count_official,
                             cards_in_source, is_physical, coverage_status) values (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s)
                           on conflict (id) do update set name=excluded.name, logo=excluded.logo, symbol=excluded.symbol,
                             release_date=excluded.release_date, count_total=excluded.count_total, count_official=excluded.count_official,
                             cards_in_source=excluded.cards_in_source, is_physical=excluded.is_physical, coverage_status=excluded.coverage_status,
                             series_id=excluded.series_id, last_seen_at=now(), archived_at=null""",
                        (set_key, lang, f"{lang}:{ser.get('id')}", sid, d["name"], d.get("logo"), d.get("symbol"), d.get("releaseDate"),
                         cc.get("total"), cc.get("official"), len(cards), physical, coverage))
            report["sets"] += 1
            if not physical: report["digital_excluded_cards"] += len(cards)
            cur.execute("select count(*) from catalog_cards where set_id=%s and archived_at is null", (set_key,))
            existing = cur.fetchone()[0]
            if existing and len(cards) < existing * (1 - SHRINK_LIMIT):
                report["quarantined_sets"].append({"set": set_key, "existing": existing, "incoming": len(cards)})
                log("shrink guard: quarantining set (no archival, no upserts)", set=set_key, existing=existing, incoming=len(cards))
                continue
            details = d.get("_details") or {}
            seen = []
            for c in cards:
                cid = f"{lang}/{c['id']}"
                seen.append(cid)
                det = details.get(c["id"]) or {}
                image = c.get("image") or det.get("image")
                if image:
                    img, src, status, note = image, "tcgdex", "unverified", None
                elif cid in overrides:
                    img, src = overrides[cid]
                    status, note = "unverified", "image manifest: " + ("TCGdex file the API omits" if src == "tcgdex-cdn" else "same set, number and name")
                else:
                    img, src, status, note = None, None, "missing", "no permitted source image for this exact printing"
                h = hashlib.sha256(json.dumps([c, det.get("updated"), img], sort_keys=True).encode()).hexdigest()
                ill = det.get("illustrator")
                cur.execute("""insert into catalog_cards (id, lang, set_id, provider_card_id, local_id, name, category, rarity, illustrator, illustrator_key,
                                 dex_ids, hp, types, stage, detail, image_base, image_source, image_status, image_note, is_physical, content_hash)
                               values (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s)
                               on conflict (id) do update set name=excluded.name, local_id=excluded.local_id, set_id=excluded.set_id,
                                 category=coalesce(excluded.category, catalog_cards.category), rarity=coalesce(excluded.rarity, catalog_cards.rarity),
                                 illustrator=coalesce(excluded.illustrator, catalog_cards.illustrator),
                                 illustrator_key=coalesce(excluded.illustrator_key, catalog_cards.illustrator_key),
                                 dex_ids=case when excluded.detail <> '{}'::jsonb then excluded.dex_ids else catalog_cards.dex_ids end,
                                 hp=coalesce(excluded.hp, catalog_cards.hp),
                                 types=case when excluded.detail <> '{}'::jsonb then excluded.types else catalog_cards.types end,
                                 stage=coalesce(excluded.stage, catalog_cards.stage),
                                 detail=case when excluded.detail <> '{}'::jsonb then excluded.detail else catalog_cards.detail end,
                                 image_base=excluded.image_base, image_source=excluded.image_source,
                                 image_status=case when catalog_cards.image_base is not distinct from excluded.image_base
                                                    and catalog_cards.image_status in ('ok','failed') then catalog_cards.image_status
                                                   else excluded.image_status end,
                                 image_note=excluded.image_note, is_physical=excluded.is_physical,
                                 content_hash=excluded.content_hash, last_seen_at=now(), archived_at=null,
                                 updated_at=case when catalog_cards.content_hash is distinct from excluded.content_hash then now() else catalog_cards.updated_at end
                               returning (xmax = 0)""",
                            (cid, lang, set_key, c["id"], c["localId"], c["name"], det.get("category"), det.get("rarity"), ill, illustrator_key(ill),
                             det.get("dexId") or [], det.get("hp"), det.get("types") or [], det.get("stage"),
                             json.dumps({k: det[k] for k in ("attacks", "abilities", "weaknesses", "resistances", "retreat", "description", "evolveFrom", "regulationMark", "variants") if k in det}),
                             img, src, status, note, physical, h))
                if cur.fetchone()[0]: report["cards_new"] += 1
                report["cards_upserted"] += 1
                for v in variants_from_card(det) if det else []:
                    cur.execute("""insert into card_variants (id, card_id, variant_key, finish, edition, subtype, stamps, foil, size, source,
                                     tcgplayer_product_id, cardmarket_product_id) values (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s)
                                   on conflict (card_id, variant_key) do update set finish=excluded.finish, edition=excluded.edition,
                                     tcgplayer_product_id=excluded.tcgplayer_product_id, cardmarket_product_id=excluded.cardmarket_product_id,
                                     last_seen_at=now(), archived_at=null""",
                                (f"{cid}#{v['variant_key']}", cid, v["variant_key"], v["finish"], v["edition"], v["subtype"], v["stamps"],
                                 v["foil"], v["size"], v["source"], v["tcgplayer_product_id"], v["cardmarket_product_id"]))
                    report["variants"] += 1
            cur.execute("update catalog_cards set archived_at=now() where set_id=%s and archived_at is null and not (id = any(%s)) returning id",
                        (set_key, seen))
            report["cards_archived"] += len(cur.fetchall())
        cur.execute("select count(*), count(*) filter (where image_status <> 'ok') from catalog_cards where is_physical and archived_at is null")
        total, missing = cur.fetchone()
        cur.execute("select count(*) from catalog_sets where is_physical and archived_at is null")
        nsets = cur.fetchone()[0]
        status = "partial" if (report["quarantined_sets"] or run.failed) else "published"
        cur.execute("""insert into catalog_versions (run_id, scope, cards_total, sets_total, images_missing, change_report, status)
                       values (%s,%s,%s,%s,%s,%s,%s) returning version""", (run.id, run.scope, total, nsets, missing, json.dumps(report), status))
        run.published_version = cur.fetchone()[0]
        cur.execute("update catalog_cards set catalog_version=%s where updated_at >= (select started_at from ingestion_runs where id=%s)",
                    (run.published_version, run.id))
        cur.execute("refresh materialized view public.artist_index")
        cur.execute("delete from catalog_stage where run_id=%s", (run.id,))
    if dry_run:
        conn.rollback(); log("dry run: rolled back publish", **{k: v for k, v in report.items() if not isinstance(v, list)})
    else:
        conn.commit()
    run.updated = report["cards_upserted"]
    return report

def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--langs", default="en,ja")
    ap.add_argument("--sets", default="", help="comma-separated TCGdex set ids (targeted repair)")
    ap.add_argument("--details", action="store_true", help="also fetch per-card details (illustrator, variants, dex ids)")
    ap.add_argument("--max-requests", type=int, default=int(os.environ.get("PA_MAX_REQUESTS", 4000)))
    ap.add_argument("--max-seconds", type=int, default=int(os.environ.get("PA_MAX_SECONDS", 3000)))
    ap.add_argument("--dry-run", action="store_true")
    a = ap.parse_args(argv)
    if not db_url():
        setup_required_exit("catalog-sync", "SUPABASE_DB_URL secret is not configured")
    conn = connect()
    langs = [x for x in a.langs.split(",") if x]
    only = set(x for x in a.sets.split(",") if x)
    budget = Budget(a.max_requests, a.max_seconds)
    with job_run(conn, "catalog-sync", "tcgdex", f"{a.langs} {a.sets}".strip(), a.dry_run) as run:
        if run is None: return
        try:
            fetch_stage(conn, run, langs, only, budget, a.details)
            report = publish(conn, run, a.dry_run)
            set_health(conn, "tcgdex-catalog", "partial" if run.failed else "ok",
                       f"v{run.published_version}: {report['cards_upserted']} cards, {report['cards_new']} new, {report['cards_archived']} archived",
                       success=True, every="6 hours")
            conn.commit()
            log("published", version=run.published_version, report=json.dumps({k: v for k, v in report.items()}))
        except Exception as e:
            conn.rollback(); set_health(conn, "tcgdex-catalog", "unavailable", repr(e)[:300]); conn.commit(); raise

if __name__ == "__main__":
    main()
