"""image-repair: full-catalog card-image audit and repair, producing the persistent image manifest.

    python -m pa_sync image-repair [--state .cache/image_state.sqlite] [--langs en,ja] [--sets a,b]
                                   [--recheck-days 30] [--retry-days 7] [--rps 12] [--workers 8]
                                   [--max-minutes 50] [--write-outputs] [--details]

Steps (resumable; every step checkpoints into the sqlite state, so an interrupted run continues):
  1. enumerate every TCGdex set page for each language (physical series only, by series metadata);
  2. optionally fetch card details for variant data (only for cards not seen before);
  3. resolve each due card: manual correction > TCGdex API image > TCGdex CDN path (API omitted the
     image) > English pokemon-tcg-data record for the same set + number + name; never another card,
     language, edition or a digital card;
  4. validate the exact URL the app loads (bytes: signature, content type, decode, size, aspect, blank),
     plus a HEAD of the high-quality file;
  5. flag byte-identical images shared by different cards (placeholders / wrong art);
  6. write the manifest (data/images/manifest_{lang}.jsonl), the app's bundled manifest, and reports;
  7. upsert public.image_registry when SUPABASE_DB_URL is configured.

Outage safety: a transient failure (timeout, 429, 5xx) never demotes a previously valid image, and a
definitive failure demotes it only on the second consecutive run. A run where most checks fail
transiently aborts without writing demotions. Manual corrections (data/curation/image_corrections.json)
always win and are never overwritten.
"""
from __future__ import annotations
import argparse, csv, hashlib, io, json, os, sqlite3, threading, time, urllib.parse
from collections import Counter, defaultdict
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone

from .common import TCGDEX, http_get, log, db_url
from .images import FallbackIndex, sniff
from .image_urls import card_image_url, tcgdex_cdn_candidates, EXTS
from .policy import classify_series, load_policy
from .variants import variants_from_card
from . import cardcorpus as ccmod

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
CORRECTIONS = os.path.join(ROOT, "data", "curation", "image_corrections.json")
MIN_W, MIN_H = 200, 280
# Image hosts whose use is covered (docs/IMAGES.md). images.scrydex.com (pokemon-tcg-data's newest sets)
# belongs to a commercial API whose terms were not accepted for this app.
FALLBACK_HOSTS = {"images.pokemontcg.io"}
# Per-host pacing (requests/second) for hosts that are not the main TCGdex origin. CardCorpus asks that single
# pictures be fetched from its image host and the bulk archive be used for everything-at-once downloads.
HOST_RPS = {"img.cardcorpus.com": 4.0, "images.pokemontcg.io": 6.0}
TRANSIENT = {"timeout", "rate_limited", "server_error"}

REASONS = {
    "no_source": "No permitted source has an image of this exact printing",
    "listed_missing": "The catalog lists an image, but the file is missing at the source",
    "not_image": "The source returned something that is not an image",
    "bad_image": "The source image failed validation (size, shape, blank or corrupt)",
    "duplicate": "Same image file as a different card; held back as a suspected placeholder or wrong art",
    "manual": "Held back by a manual correction",
    "fallback_host_not_permitted": "A matching English record exists, but its image is hosted by a commercial service whose terms do not cover this app",
    "ja_no_license": "No permitted source has an image of this Japanese printing; official images are not licensed for reuse",
    "identity_review": "A candidate image was found but its identity is not yet confirmed; held for review",
    "candidate_rejected": "A candidate image contradicts this card's printed details and was rejected",
    "deferred": "The image source was rate-limited or unavailable during the check; it will be retried",
}
# Dashboard buckets (never merged into one "complete" number).
BUCKETS = ["exact_verified", "awaiting_identity_review", "reference_page_only", "permission_unresolved",
           "deferred_rate_limited", "broken_url", "rejected_candidate", "no_source"]

def utcnow() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

class RateLimiter:
    """Shared token spacing across worker threads (requests per second)."""
    def __init__(self, rps: float):
        self.gap, self.lock, self.next = 1.0 / rps, threading.Lock(), time.monotonic()
    def wait(self):
        with self.lock:
            t = max(self.next, time.monotonic()); self.next = t + self.gap
        d = t - time.monotonic()
        if d > 0: time.sleep(d)

# ───────────── state ─────────────

SCHEMA = """
create table if not exists sets(lang text, set_id text, serie text, name text, cards int, physical int, fetched_at text,
  primary key(lang,set_id));
create table if not exists cards(key text primary key, lang text, set_id text, set_name text, serie text, local_id text,
  name text, api_image text, variants text, detail_at text, seen_at text);
create table if not exists manifest(key text primary key, state text, source text, source_id text, url text, ext text,
  high int, w int, h int, mime text, bytes int, sha text, dhash text, match text, issue text, detail text,
  category text, fails int default 0, checked_at text, first_ok_at text);
create table if not exists attempts(key text, url text, result text, http int, at text);
create table if not exists meta(k text primary key, v text);
"""

def open_state(path: str) -> sqlite3.Connection:
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    db = sqlite3.connect(path, check_same_thread=False)
    db.executescript(SCHEMA)
    cols = {r[1] for r in db.execute("pragma table_info(manifest)")}
    for c, t in (("depicts", "text"), ("stamp_score", "real"), ("evidence", "text")):
        if c not in cols: db.execute(f"alter table manifest add column {c} {t}")
    ccols = {r[1] for r in db.execute("pragma table_info(cards)")}
    if "ident" not in ccols: db.execute("alter table cards add column ident text")
    return db

def seed_from_manifest(db, langs):
    """Fresh state (e.g. new CI runner): start from the committed manifest so last good mappings survive."""
    if db.execute("select count(*) from manifest").fetchone()[0]:
        return 0
    n = 0
    for lang in langs:
        p = os.path.join(ROOT, "data", "images", f"manifest_{lang}.jsonl")
        if not os.path.exists(p): continue
        for line in open(p, encoding="utf-8"):
            r = json.loads(line)
            db.execute("""insert or replace into manifest(key,state,source,source_id,url,ext,high,w,h,mime,bytes,sha,dhash,match,
                          issue,detail,category,fails,checked_at,first_ok_at,depicts,stamp_score,evidence) values (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)""",
                       (r["key"], r["state"], r.get("source"), r.get("source_id"), r.get("url"), r.get("ext"), r.get("high"),
                        r.get("w"), r.get("h"), r.get("mime"), r.get("bytes"), r.get("sha"), r.get("dhash"), r.get("match"),
                        r.get("issue"), r.get("detail"), r.get("category"), r.get("fails", 0), r.get("checked"), r.get("first_ok"),
                        r.get("depicts"), r.get("stamp_score"),
                        json.dumps(r["evidence"], ensure_ascii=False) if r.get("evidence") else None))
            # Variant data too, so a fresh runner only fetches details for genuinely new cards.
            db.execute("""insert or ignore into cards(key, lang, set_id, local_id, name, variants, detail_at, ident)
                          values (?,?,?,?,?,?,?,?)""",
                       (r["key"], lang, r.get("set"), r.get("local"), r.get("name"),
                        json.dumps(r["variants"]) if r.get("variants") is not None else None,
                        r.get("checked") if r.get("variants") is not None else None,
                        json.dumps(r["ident"], ensure_ascii=False) if r.get("ident") else None))
            n += 1
    db.commit()
    return n

# ───────────── fetching + validation ─────────────

class CircuitOpen(Exception):
    pass

class Net:
    """Host-wide pacing, plus a circuit breaker per host: after repeated 429/503 answers the host is left alone for a
    cooldown (doubling each time) and checks against it are reported as deferred, never as missing images."""
    TRIP = 5            # consecutive rate-limit/unavailable answers that open the circuit
    COOLDOWN = 120.0    # seconds, doubled on each re-trip
    def __init__(self, rps: float, host_rps: dict | None = None):
        self.default_rps = rps; self.host_rps = dict(HOST_RPS, **(host_rps or {}))
        self.limiters: dict[str, RateLimiter] = {}; self.count = 0; self.lock = threading.Lock()
        self.strikes: Counter = Counter(); self.open_until: dict[str, float] = {}; self.trips: Counter = Counter()
        self.by_host: Counter = Counter()
    def _limiter(self, host):
        with self.lock:
            if host not in self.limiters:
                self.limiters[host] = RateLimiter(self.host_rps.get(host, self.default_rps))
            return self.limiters[host]
    def circuit_open(self, host) -> bool:
        return time.monotonic() < self.open_until.get(host, 0)
    def _note(self, host, status):
        with self.lock:
            if status in (429, 503):
                self.strikes[host] += 1
                if self.strikes[host] >= self.TRIP:
                    self.trips[host] += 1; self.strikes[host] = 0
                    self.open_until[host] = time.monotonic() + self.COOLDOWN * 2 ** (self.trips[host] - 1)
                    log(f"image-repair: circuit open for {host} ({self.trips[host]}x); deferring its checks")
            elif status is not None:
                self.strikes[host] = 0
    def get(self, url: str, accept="image/*", method="GET"):
        host = urllib.parse.urlparse(url).hostname or ""
        if self.circuit_open(host):
            return 429, {"x-deferred": "circuit-open"}, b""
        self._limiter(host).wait()
        with self.lock: self.count += 1; self.by_host[host] += 1
        st, hd, body = self._get(url, accept, method)
        self._note(host, st)
        return st, hd, body
    def _get(self, url: str, accept, method):
        if method == "HEAD":
            import urllib.request, urllib.error
            req = urllib.request.Request(url, method="HEAD", headers={"User-Agent": "PocketArchive-Sync/1.0"})
            try:
                with urllib.request.urlopen(req, timeout=30) as r:
                    return r.status, {k.lower(): v for k, v in r.headers.items()}, b""
            except urllib.error.HTTPError as e:
                return e.code, {}, b""
            except Exception:
                return None, {}, b""
        try:
            return http_get(url, accept=accept, retries=3, timeout=40)
        except Exception:
            return None, {}, b""

def dhash(im) -> str:
    g = im.convert("L").resize((9, 8))
    px = list(g.getdata())
    bits = 0
    for r in range(8):
        for c in range(8):
            bits = (bits << 1) | (px[r * 9 + c] > px[r * 9 + c + 1])
    return f"{bits:016x}"

def check_url(net: Net, url: str) -> dict:
    """Validate the bytes at url. result is ok or a failure code; transient codes never demote."""
    st, hd, body = net.get(url)
    out = {"url": url, "http": st, "mime": hd.get("content-type"), "bytes": len(body), "result": "ok", "detail": ""}
    if st is None: out["result"] = "timeout"; return out
    if st == 429: out["result"] = "rate_limited"; return out
    if st >= 500: out["result"] = "server_error"; return out
    if st != 200: out["result"] = "http_error"; out["detail"] = f"HTTP {st}"; return out
    kind = sniff(body) or ("avif" if body[4:12] in (b"ftypavif", b"ftypavis") else None)
    if not kind or not (out["mime"] or "").startswith("image/"):
        out["result"] = "not_image"; out["detail"] = f"content-type {out['mime']}, signature {kind}"; return out
    out["sha"] = hashlib.sha256(body).hexdigest()
    try:
        from PIL import Image, ImageStat
        im = Image.open(io.BytesIO(body)); im.load()
        w, h = im.size; out.update(w=w, h=h)
        if w < MIN_W or h < MIN_H:
            out["result"] = "bad_image"; out["detail"] = f"{w}x{h} is too small"; return out
        r = w / h
        if not (0.55 <= r <= 0.85 or 1.18 <= r <= 1.8):
            out["result"] = "bad_image"; out["detail"] = f"aspect {r:.2f} is not a card"; return out
        rgba = im.convert("RGBA")
        if rgba.getchannel("A").getextrema()[1] < 16:
            out["result"] = "bad_image"; out["detail"] = "fully transparent"; return out
        sd = ImageStat.Stat(im.convert("L").resize((64, 88))).stddev[0]
        if sd < 6:
            out["result"] = "bad_image"; out["detail"] = f"near-uniform image (stddev {sd:.1f})"; return out
        out["dhash"] = dhash(im)
    except Exception as e:
        out["result"] = "bad_image"; out["detail"] = f"does not decode ({type(e).__name__})"
    return out

def check_tcgdex_base(net: Net, base: str) -> dict:
    """Try the formats the CDN may hold; the first that validates is recorded. Then HEAD the high file."""
    first = None
    for ext in EXTS:
        r = check_url(net, card_image_url(base, "low", ext))
        r["ext"] = ext
        if r["result"] == "ok":
            st, hd, _ = net.get(card_image_url(base, "high", ext), method="HEAD")
            r["high"] = 1 if st == 200 and (hd.get("content-type") or "").startswith("image/") else 0
            return r
        first = first or r
        if r["result"] in TRANSIENT:
            return r  # do not hammer an origin that is failing
    return first

# ───────────── resolution ─────────────

def load_corrections() -> dict:
    if not os.path.exists(CORRECTIONS): return {}
    return {k: v for k, v in json.load(open(CORRECTIONS, encoding="utf-8")).items() if not k.startswith("_")}

def resolve(net: Net, card: dict, prev: dict | None, corrections: dict, fallback, set_info: dict,
            cc_assess=None) -> dict:
    key, lang = card["key"], card["lang"]
    now = utcnow()
    rec = {"key": key, "checked_at": now, "fails": 0, "attempts": []}

    def accept(r, source, source_id, url, category, match="exact_printing", note="", **extra):
        rec.update(state="ok", source=source, source_id=source_id, url=url, ext=r.get("ext"), high=r.get("high", 1),
                   w=r.get("w"), h=r.get("h"), mime=r.get("mime"), bytes=r.get("bytes"), sha=r.get("sha"),
                   dhash=r.get("dhash"), match=match, issue=None, detail=note, category=category, **extra)
        return rec

    corr = corrections.get(key)
    if corr and corr.get("unresolved"):
        rec.update(state="unresolved", issue="manual", detail=corr["unresolved"], category="B", source="manual")
        return rec
    if corr and corr.get("url"):
        u = corr["url"]
        r = check_tcgdex_base(net, u) if "assets.tcgdex.net" in u else check_url(net, u)
        rec["attempts"].append((u, r["result"], r["http"]))
        if r["result"] == "ok":
            return accept(r, "manual", corr.get("source_id"), u, "manual", corr.get("match", "exact_printing"), corr.get("note", ""))

    transient = False
    listed_failed = None
    blocked_fallback = None
    fallback_failed = None
    candidates = []
    if card["api_image"]:
        candidates.append(("tcgdex", card["key"].split("/", 1)[1], card["api_image"], None))
    for b in tcgdex_cdn_candidates(lang, card["serie"], card["set_id"], urllib.parse.quote(card["local_id"])):
        if b != card["api_image"]:
            candidates.append(("tcgdex-cdn", f"{lang}/{card['set_id']}/{card['local_id']}", b, "A"))
    for source, sid, base, cat in candidates:
        r = check_tcgdex_base(net, base)
        rec["attempts"].append((card_image_url(base, "low", r.get("ext") or "png"), r["result"], r["http"]))
        if r["result"] == "ok":
            # A: the API omitted the image, or the app asked for a format the CDN does not hold.
            category = cat or ("A" if r["ext"] != "png" else None)
            note = "API record has no image; file found at the TCGdex CDN path for this exact set and number" if cat else ""
            return accept(r, source, sid, base, category, note=note)
        if r["result"] in TRANSIENT: transient = True
        if source == "tcgdex": listed_failed = r
    if lang == "en" and fallback is not None and set_info:
        url, why = fallback.resolve(set_info, card["local_id"], card["name"])
        if url and urllib.parse.urlparse(url).hostname not in FALLBACK_HOSTS:
            blocked_fallback = url
            url = None
        if url:
            r = check_url(net, url)
            rec["attempts"].append((url, r["result"], r["http"]))
            if r["result"] == "ok":
                r["ext"] = url.rsplit(".", 1)[-1]
                return accept(r, "pokemontcg", why, url, "A" if listed_failed else None,
                              note="Same set, number and name in pokemon-tcg-data")
            if r["result"] in TRANSIENT: transient = True
            fallback_failed = (url, r)

    # CardCorpus: only when its record is corroborated as this exact printing (cardcorpus.assess).
    cc_review = cc_rejected = cc_failed = None
    if cc_assess is not None:
        a = cc_assess(card)
        if a and a.get("verdict") == "exact":
            u = ccmod.picture_url(a["picture"])
            r = check_url(net, u)
            rec["attempts"].append((u, r["result"], r["http"]))
            if r["result"] == "ok":
                r["ext"] = "avif"; r["high"] = 1
                return accept(r, "cardcorpus", f"{a['cc_set']}/{a['cc_card']}", u, "C",
                              note=f"CardCorpus {a['cc_set']} {a.get('cc_printed') or a['cc_card']} {a.get('cc_name')}; rule {a['rule']}",
                              depicts=ccmod.depicts_for(a), evidence=a)
            if r["result"] in TRANSIENT: transient = True
            cc_failed = (u, r, a)
        elif a and a.get("verdict") == "review":
            cc_review = a
        elif a and a.get("verdict") == "reject":
            cc_rejected = a

    # Nothing validated this run.
    if prev and prev.get("state") == "ok":
        if transient:
            rec.update({k: prev.get(k) for k in ("state", "source", "source_id", "url", "ext", "high", "w", "h", "mime", "bytes",
                                                 "sha", "dhash", "match", "category")})
            rec.update(issue="recheck_transient", detail="source unreachable; keeping the last good image", fails=prev.get("fails", 0))
            return rec
        if (prev.get("fails") or 0) < 1:
            rec.update({k: prev.get(k) for k in ("state", "source", "source_id", "url", "ext", "high", "w", "h", "mime", "bytes",
                                                 "sha", "dhash", "match", "category")})
            rec.update(issue="recheck_failed_once", detail="failed once; demoted if it fails again next run", fails=1)
            return rec
    if transient and not listed_failed:
        rec.update(state="unresolved", issue="deferred", detail="source rate-limited or unreachable during check; retried next run",
                   category="D", evidence=cc_failed[2] if cc_failed else None)
        return rec
    if cc_review:
        rec.update(state="review", issue="identity_review", category="B", source="cardcorpus",
                   source_id=f"{cc_review['cc_set']}/{cc_review['cc_card']}", url=ccmod.picture_url(cc_review["picture"]),
                   detail=cc_review.get("review_reason", ""), evidence=cc_review)
        return rec
    if cc_failed:
        u, r, a = cc_failed
        rec.update(state="unresolved", issue="bad_image" if r["result"] in ("bad_image", "not_image") else "listed_missing",
                   category="C", source="cardcorpus", source_id=f"{a['cc_set']}/{a['cc_card']}",
                   detail=f"CardCorpus picture failed validation ({r['result']} {r.get('http') or ''} {r.get('detail', '')})".strip(),
                   evidence=a)
        return rec
    if cc_rejected and not listed_failed:
        rec.update(state="unresolved", issue="candidate_rejected", category="B", source="cardcorpus",
                   detail="; ".join(cc_rejected["conflicts"]), evidence=cc_rejected)
        return rec
    if listed_failed:
        code = {"http_error": "listed_missing", "not_image": "not_image"}.get(listed_failed["result"], "bad_image")
        rec.update(state="unresolved", issue=code, detail=listed_failed.get("detail", ""), category="C")
    elif fallback_failed:
        u, r = fallback_failed
        rec.update(state="unresolved", issue="no_source", category="C",
                   detail=f"no image at TCGdex; pokemon-tcg-data matches by set, number and name but its image failed ({r['result']} {r.get('http') or ''} {r.get('detail', '')})".strip())
    elif blocked_fallback:
        rec.update(state="unresolved", issue="fallback_host_not_permitted", category="C",
                   detail=f"pokemon-tcg-data matches by set, number and name, but the image is on {urllib.parse.urlparse(blocked_fallback).hostname}")
    else:
        rec.update(state="unresolved", issue="ja_no_license" if lang == "ja" else "no_source",
                   detail="no image at TCGdex (API or CDN)" + ("; no same set+number+name record in pokemon-tcg-data" if lang == "en" else ""),
                   category="C")
    return rec

# ───────────── enumerate ─────────────

def api_json(net: Net, url: str):
    st, _, body = net.get(url, accept="application/json")
    if st == 200: return json.loads(body)
    if st == 404: return None
    raise RuntimeError(f"catalog request failed: HTTP {st} for {url}")

def enumerate_catalog(db, net, langs, only_sets, refresh_hours=20):
    policy = load_policy()
    set_details = {}
    for lang in langs:
        for s in api_json(net, f"{TCGDEX}/{lang}/sets") or []:
            if only_sets and s["id"] not in only_sets: continue
            row = db.execute("select fetched_at, physical from sets where lang=? and set_id=?", (lang, s["id"])).fetchone()
            fresh = row and row[0] and (time.time() - datetime.strptime(row[0], "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc).timestamp()) < refresh_hours * 3600
            if fresh:
                continue
            d = api_json(net, f"{TCGDEX}/{lang}/sets/{urllib.parse.quote(s['id'])}")
            if not d: continue
            serie = (d.get("serie") or {}).get("id", "")
            _, physical, _ = classify_series(lang, serie, policy)
            set_details[(lang, s["id"])] = d
            now = utcnow()
            db.execute("insert or replace into sets values (?,?,?,?,?,?,?)", (lang, s["id"], serie, d.get("name"), len(d.get("cards") or []), int(physical), now))
            if physical:
                for c in d.get("cards") or []:
                    key = f"{lang}/{c['id']}"
                    old = db.execute("select variants, detail_at from cards where key=?", (key,)).fetchone()
                    db.execute("""insert or replace into cards values (?,?,?,?,?,?,?,?,?,?,?)""",
                               (key, lang, s["id"], d.get("name"), serie, c["localId"], c["name"], c.get("image"),
                                old[0] if old else None, old[1] if old else None, now))
            db.commit()
    return set_details

def fetch_details(db, net, langs, workers, deadline):
    todo = db.execute(f"select key from cards where detail_at is null and lang in ({','.join('?'*len(langs))})", langs).fetchall()
    log(f"image-repair: fetching details for {len(todo)} cards")
    def one(key):
        if time.monotonic() > deadline: return key, None
        lang, cid = key.split("/", 1)
        try: return key, api_json(net, f"{TCGDEX}/{lang}/cards/{urllib.parse.quote(cid)}")
        except Exception: return key, None
    n = 0
    with ThreadPoolExecutor(workers) as ex:
        for key, d in ex.map(one, [k for (k,) in todo]):
            if d is None: continue
            v = [x["variant_key"] for x in variants_from_card(d)]
            db.execute("update cards set variants=?, detail_at=? where key=?", (json.dumps(v), utcnow(), key))
            # The detail record can carry an image the set listing lacked.
            if d.get("image"):
                db.execute("update cards set api_image=coalesce(api_image, ?) where key=?", (d["image"], key))
            n += 1
            if n % 500 == 0: db.commit(); log(f"image-repair: details {n}")
    db.commit()

def fetch_identity(db, net, keys, workers, deadline):
    """TCGdex card details used to corroborate a candidate from another source: Pokedex numbers, card type, HP,
    illustrator. Only for cards without a validated image, and only once per card."""
    have = {k for (k,) in db.execute("select key from cards where ident is not null")}
    todo = [k for k in keys if k not in have]
    if not todo: return
    log(f"image-repair: fetching identity details for {len(todo)} cards")
    def one(key):
        if time.monotonic() > deadline: return key, None
        lang, cid = key.split("/", 1)
        try: return key, api_json(net, f"{TCGDEX}/{lang}/cards/{urllib.parse.quote(cid)}")
        except Exception: return key, None
    n = 0
    with ThreadPoolExecutor(workers) as ex:
        for key, d in ex.map(one, todo):
            if not d: continue
            ident = {"dexId": d.get("dexId"), "category": d.get("category"), "hp": d.get("hp"), "illustrator": d.get("illustrator")}
            db.execute("update cards set ident=? where key=?", (json.dumps(ident, ensure_ascii=False), key))
            n += 1
            if n % 500 == 0: db.commit(); log(f"image-repair: identity {n}/{len(todo)}")
    db.commit()

def make_cc_assess(db, cc):
    sib_cache = {}
    lock = threading.RLock()
    def siblings(lang, set_id):
        with lock:
            if (lang, set_id) not in sib_cache:
                rows = db.execute("select key, name, local_id, ident from cards where lang=? and set_id=?", (lang, set_id)).fetchall()
                sib_cache[(lang, set_id)] = [{"key": k, "name": n, "local_id": li, "dexId": (json.loads(i) or {}).get("dexId") if i else None}
                                             for k, n, li, i in rows]
            return sib_cache[(lang, set_id)]
    def assess_card(card):
        with lock:
            row = db.execute("select ident from cards where key=?", (card["key"],)).fetchone()
        ident = json.loads(row[0]) if row and row[0] else None
        try:
            with lock:  # the CardCorpus object caches set files; keep it single-threaded
                return ccmod.assess(cc, card, ident, siblings(card["lang"], card["set_id"]))
        except Exception as e:
            log(f"image-repair: CardCorpus lookup failed for {card['key']} ({type(e).__name__})")
            return None
    return assess_card

# ───────────── outputs ─────────────

MANIFEST_FIELDS = ["key", "state", "source", "source_id", "url", "ext", "high", "w", "h", "mime", "bytes", "sha", "dhash",
                   "match", "issue", "detail", "category", "fails", "checked", "first_ok", "depicts", "stamp_score", "evidence", "set", "local", "name",
                   "variants", "ident"]

def manifest_rows(db, lang):
    q = """select m.key,m.state,m.source,m.source_id,m.url,m.ext,m.high,m.w,m.h,m.mime,m.bytes,m.sha,m.dhash,m.match,m.issue,m.detail,
                  m.category,m.fails,m.checked_at,m.first_ok_at,m.depicts,m.stamp_score,m.evidence,c.set_id,c.local_id,c.name,c.variants,
                  c.ident
           from manifest m join cards c on c.key=m.key join sets s on s.lang=c.lang and s.set_id=c.set_id
           where c.lang=? and s.physical=1 order by m.key"""
    for row in db.execute(q, (lang,)):
        r = dict(zip(MANIFEST_FIELDS, row))
        r["variants"] = json.loads(r["variants"]) if r["variants"] else None
        r["evidence"] = json.loads(r["evidence"]) if r["evidence"] else None
        # Identity details are kept only where they back a non-TCGdex decision (keeps the file small).
        r["ident"] = json.loads(r["ident"]) if r["ident"] and (r["evidence"] or r["state"] != "ok") else None
        yield {k: v for k, v in r.items() if v is not None}

def mark_duplicates(db):
    """Byte-identical files on different cards (other than the same number re-listed) are suspect."""
    groups = db.execute("""select m.sha, group_concat(m.key, '|') from manifest m where m.state='ok' and m.sha is not null
                           group by m.sha having count(*) > 1""").fetchall()
    flagged = 0
    for sha, keys in groups:
        names = {db.execute("select name from cards where key=?", (k,)).fetchone()[0] for k in keys.split("|")}
        for k in keys.split("|"):
            if db.execute("select source from manifest where key=?", (k,)).fetchone()[0] == "manual":
                continue
            db.execute("update manifest set state='suspect', issue='duplicate', detail=? where key=?",
                       (f"same file as {len(keys.split('|')) - 1} other card(s); names {sorted(names)[:4]}", k))
            flagged += 1
    db.commit()
    return flagged

def write_outputs(db, langs, before: dict | None):
    gen = utcnow()
    os.makedirs(os.path.join(ROOT, "data", "images"), exist_ok=True)
    os.makedirs(os.path.join(ROOT, "docs", "reports"), exist_ok=True)
    app = {"v": 3, "generated": gen, "reasons": REASONS, "repair": {}, "full": {}, "ext": {}, "lowOnly": [], "unresolved": {}, "depicts": {},
           "cc": {}, "names": {}}
    review = {"generated": gen, "rules": ccmod.RULES, "attribution": ccmod.ATTRIBUTION, "items": []}
    refs = _official_refs()
    summary = {"generated": gen, "langs": {}}
    health = {"generated": gen[:10], "langs": []}
    policy_counts = {}
    for lang in langs:
        rows = list(manifest_rows(db, lang))
        with open(os.path.join(ROOT, "data", "images", f"manifest_{lang}.jsonl"), "w", encoding="utf-8") as f:
            for r in rows:
                f.write(json.dumps(r, ensure_ascii=False, separators=(",", ":")) + "\n")
        by_state, by_source, by_issue, by_cat = Counter(), Counter(), Counter(), Counter()
        per_set = defaultdict(lambda: Counter())
        variants_total = variants_exact = variants_base = other_editions = 0
        depicts_counter = Counter()
        unresolved_rows = []
        buckets = Counter(); set_buckets = defaultdict(Counter)
        sets = db.execute("select set_id, name, serie, cards from sets where lang=? and physical=1", (lang,)).fetchall()
        excluded = db.execute("select coalesce(sum(cards),0) from sets where lang=? and physical=0", (lang,)).fetchone()[0]
        names = {s[0]: (s[1], s[2]) for s in sets}
        for r in rows:
            by_state[r["state"]] += 1
            st = per_set[r["set"]]; st["cards"] += 1
            if r["state"] == "ok":
                by_source[r["source"]] += 1
                st["tcgdex" if r["source"] == "tcgdex" else "repaired" if r["source"] in ("tcgdex-cdn", "manual") else "fallback"] += 1
                if r.get("category"): by_cat[r["category"]] += 1
                vs = r.get("variants") or []
                nv = len(vs) or 1
                variants_total += nv
                if nv == 1: variants_exact += 1
                else: variants_base += nv
                if r.get("depicts"):
                    depicts_counter[r["depicts"]] += 1
                    if r["depicts"] == "1st-edition":
                        other_editions += sum(1 for k in vs if k != "firstEdition" and not (k.count("|") >= 2 and
                                              any(st.startswith("1st-edition") for st in k.split("|")[2].split(","))))
                key = r["key"]
                if r["source"] == "tcgdex-cdn" or (r["source"] == "manual" and "assets.tcgdex.net" in (r.get("url") or "")):
                    app["repair"][key] = r["url"]
                elif r["source"] in ("pokemontcg", "manual"):
                    app["full"][key] = r["url"]
                elif r["source"] == "cardcorpus":
                    app["cc"][key] = (r.get("evidence") or {}).get("picture") or r["url"].rsplit("/", 1)[-1].split(".")[0]
                if r["source"] in ("tcgdex", "tcgdex-cdn") and r.get("ext") and r["ext"] != "png":
                    app["ext"][key] = r["ext"]
                if r.get("depicts"):
                    app["depicts"][key] = r["depicts"]
                if r.get("high") == 0:
                    app["lowOnly"].append(key)
            else:
                st["unresolved" if r["state"] in ("unresolved", "review") else "suspect"] += 1
                by_issue[r.get("issue")] += 1
                app["unresolved"][r["key"]] = r.get("issue") or "no_source"
                unresolved_rows.append(r)
            ev = r.get("evidence") or {}
            nc = ev.get("name_correction")
            if nc and r["state"] == "ok":
                app["names"][r["key"]] = nc["printed"]
            if ev.get("picture"):
                review["items"].append({"key": r["key"], "status": "accepted" if r["state"] == "ok" else r["state"],
                    "set": r["set"], "serie": names.get(r["set"], ("", ""))[1], "number": r.get("local"), "name": r.get("name"), "picture": ev["picture"],
                    "ccSet": ev.get("cc_set"), "ccSetName": ev.get("cc_set_name"), "ccCard": ev.get("cc_card"),
                    "ccName": ev.get("cc_name"), "ccEnglish": ev.get("cc_english"), "printed": ev.get("cc_printed"),
                    "photoVariant": ev.get("photo_variant"), "rule": ev.get("rule"), "evidence": ev.get("evidence", []),
                    "conflicts": ev.get("conflicts", []) + ([ev["review_reason"]] if ev.get("review_reason") else []),
                    "nameCorrection": bool(nc)})
            bucket = _bucket(r, refs)
            buckets[bucket] += 1; set_buckets[r["set"]][bucket] += 1
        total = len(rows)
        ok = by_state["ok"]
        summary["langs"][lang] = {
            "eligible_cards": total, "validated": ok, "unresolved": by_state["unresolved"], "suspect": by_state["suspect"],
            "awaiting_review": by_state["review"],
            "coverage_pct": round(100 * ok / total, 2) if total else 0,
            "by_source": dict(by_source), "repairs_by_category": dict(by_cat), "unresolved_by_issue": dict(by_issue),
            "variants": {"total": variants_total, "exact_image": variants_exact, "base_reference": variants_base},
            "edition_stamp": {"images": dict(depicts_counter), "non_first_edition_variants_on_first_edition_images": other_editions},
            "excluded_non_physical_cards": excluded,
            "dashboard": {b: buckets[b] for b in BUCKETS},
            "set_names": {sid: [n, se] for sid, (n, se) in sorted(names.items())},
            "dashboard_by_era": _by_era(set_buckets, names),
            "before": (before or {}).get(lang),
        }
        with open(os.path.join(ROOT, "docs", "reports", f"image_unresolved_{lang}.csv"), "w", newline="", encoding="utf-8") as f:
            w = csv.writer(f)
            w.writerow(["card_key", "set_id", "set_name", "serie", "local_id", "name", "state", "bucket", "issue", "category",
                        "detail", "candidate_source", "candidate_record", "candidate_url", "official_page", "next_action"])
            for r in unresolved_rows:
                b = _bucket(r, refs)
                w.writerow([r["key"], r["set"], names.get(r["set"], ("", ""))[0], names.get(r["set"], ("", ""))[1], r["local"],
                            r["name"], r["state"], b, r.get("issue"), r.get("category"), r.get("detail", ""),
                            r.get("source") or "", r.get("source_id") or "", r.get("url") or "", refs.get(r["key"], ""),
                            NEXT_ACTION.get(b, "")])
        gaps = []
        for sid, c in per_set.items():
            if c["unresolved"] or c["suspect"] or c["fallback"] or c["repaired"]:
                gaps.append({"id": sid, "name": names.get(sid, ("", ""))[0], "serie": names.get(sid, ("", ""))[1], "cards": c["cards"],
                             "tcgdex": c["tcgdex"], "repaired": c["repaired"], "fallback": c["fallback"],
                             "unresolved": c["unresolved"] + c["suspect"]})
        gaps.sort(key=lambda g: (-g["unresolved"], g["id"]))
        summary["langs"][lang]["sets_with_gaps"] = gaps
        health["langs"].append({"lang": lang, "physical": total, "tcgdex": by_source["tcgdex"],
                                "fallback": by_source["pokemontcg"], "repaired": by_source["tcgdex-cdn"] + by_source["manual"],
                                "unresolved": by_state["unresolved"] + by_state["suspect"] + by_state["review"], "digitalExcluded": excluded,
                                "cardcorpus": by_source["cardcorpus"],
                                "note": f"Every listed URL was fetched and its bytes validated ({gen[:10]}).",
                                "sets": [{k: g[k] for k in ("id", "name", "cards", "tcgdex", "fallback", "unresolved")} | {"repaired": g["repaired"]}
                                         for g in gaps if g["unresolved"]]})
    app["lowOnly"].sort()
    json.dump(app, open(os.path.join(ROOT, "PocketArchive", "Resources", "image_manifest.json"), "w"), separators=(",", ":"), sort_keys=True)
    review["items"].sort(key=lambda x: (x["status"] == "accepted", x["key"]))
    # Catalog name corrections with their evidence (the catalog's original value is kept; the app shows both).
    with open(os.path.join(ROOT, "docs", "reports", "catalog_name_corrections.csv"), "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["card_key", "catalog_name", "printed_name", "english_name", "printed_number", "source_record", "basis", "status"])
        for lang in langs:
            for r in manifest_rows(db, lang):
                nc = (r.get("evidence") or {}).get("name_correction")
                if nc:
                    ev = r["evidence"]
                    w.writerow([r["key"], nc["catalog"], nc["printed"], nc.get("english") or "", ev.get("cc_printed") or "",
                                f"cardcorpus:{ev.get('cc_set')}/{ev.get('cc_card')}", nc["basis"],
                                "applied (image accepted)" if r["state"] == "ok" else r["state"]])
    json.dump(review, open(os.path.join(ROOT, "PocketArchive", "Resources", "image_review.json"), "w", encoding="utf-8"),
              separators=(",", ":"), ensure_ascii=False)
    json.dump(health, open(os.path.join(ROOT, "PocketArchive", "Resources", "image_health.json"), "w"), separators=(",", ":"), ensure_ascii=False)
    json.dump(summary, open(os.path.join(ROOT, "docs", "reports", "image_coverage.json"), "w"), indent=1, ensure_ascii=False)
    write_markdown(summary)
    return summary

NEXT_ACTION = {
    "awaiting_identity_review": "Compare the candidate with the printed card in the app's Image Review screen; accept or reject with a reason",
    "reference_page_only": "Official page known; no permitted image source yet. Re-check CardCorpus after its next snapshot, or add a reviewed scan",
    "permission_unresolved": "Image exists on a host whose terms are not accepted for this app; needs an account/licence decision",
    "deferred_rate_limited": "Source was rate-limited or down; the next scheduled run retries it",
    "broken_url": "Source lists an image but the file is missing or invalid; report upstream and re-check",
    "rejected_candidate": "Candidate contradicts the printed details; check the catalog record and the source mapping",
    "no_source": "No candidate in any integrated source; needs a new source or a reviewed scan",
}

PERMISSION = {
    "tcgdex": "TCGdex public image CDN, intended for apps (tcgdex.dev)",
    "tcgdex-cdn": "TCGdex public image CDN, same set and number path",
    "pokemontcg": "Pokemon TCG API public image host (pokemon-tcg-data, MIT metadata)",
    "cardcorpus": "CardCorpus image host, single pictures as documented; data CC BY 4.0 with attribution; artwork (c) The Pokemon Company",
    "manual": "Manual correction reviewed by a maintainer",
}

def _official_refs() -> dict:
    p = os.path.join(ROOT, "PocketArchive", "Resources", "ja_official_refs.json")
    if not os.path.exists(p): return {}
    d = json.load(open(p, encoding="utf-8"))
    return {k: d["page"].replace("{}", str(v)) for k, v in d.get("ids", {}).items()}

def _bucket(r: dict, refs: dict) -> str:
    st, issue = r["state"], r.get("issue")
    if st == "ok": return "exact_verified"
    if st == "review": return "awaiting_identity_review"
    if issue in ("deferred",) or r.get("category") == "D": return "deferred_rate_limited"
    if issue == "fallback_host_not_permitted": return "permission_unresolved"
    if issue in ("listed_missing", "not_image", "bad_image", "duplicate"): return "broken_url"
    if issue == "candidate_rejected": return "rejected_candidate"
    if r["key"] in refs: return "reference_page_only"
    return "no_source"

ERA_ORDER = []
def _by_era(set_buckets, names) -> dict:
    out = defaultdict(Counter)
    for sid, c in set_buckets.items():
        out[names.get(sid, ("", "?"))[1] or "?"].update(c)
    return {e: dict(c) for e, c in sorted(out.items())}

def write_markdown(summary):
    L = [f"# Image coverage report", "", f"Generated {summary['generated']} by `python -m pa_sync image-repair`. "
         "Every number below comes from fetching the exact URL the app loads and validating its bytes.", ""]
    for lang, s in summary["langs"].items():
        L += [f"## {'English' if lang == 'en' else 'Japanese'}", "",
              f"| | count |", "|---|---:|",
              f"| Eligible physical cards | {s['eligible_cards']} |",
              f"| Validated image | {s['validated']} ({s['coverage_pct']}%) |",
              f"| Unresolved | {s['unresolved']} |", f"| Candidate awaiting identity review | {s.get('awaiting_review', 0)} |", f"| Suspected placeholder / wrong art | {s['suspect']} |",
              f"| Excluded non-physical (TCG Pocket) | {s['excluded_non_physical_cards']} |", "",
              "Coverage dashboard (separate states; never summed into one \"complete\" figure):", "",
              "| state | cards |", "|---|---:|", *[f"| {k.replace('_', ' ')} | {v} |" for k, v in s.get("dashboard", {}).items()], "",
              f"Variant level (on cards with a verified image): {s['variants']['exact_image']} variants are the printing's only "
              f"listed variant, so the image is that exact variant; {s['variants']['base_reference']} variants share their printing's "
              "base image and are labelled \"Base-printing image; finish not shown\" (not counted as exact variant scans).", "",
              "By era: | era | " + " | ".join(b.replace("_", " ") for b in BUCKETS) + " |", "|---|" + "---:|" * len(BUCKETS),
              *[f"| {e} | " + " | ".join(str(c.get(b, 0)) for b in BUCKETS) + " |" for e, c in s.get("dashboard_by_era", {}).items()], ""]
        b = s.get("before")
        if b:
            L += [f"Before this repair: {b['images_claimed']} of {b['of']} cards had an image URL "
                  f"({b['tcgdex_listed']} listed by TCGdex" + (f", {b['fallback']} English fallbacks" if b.get("fallback") else "") +
                  f"), {b['unresolved']} had none; the listed URLs were {b['validated']}. "
                  f"After: {s['validated']} validated (+{s['validated'] - b['images_claimed']}), {s['unresolved'] + s['suspect']} unresolved.", ""]
        L += ["By source: " + ", ".join(f"{k} {v}" for k, v in sorted(s["by_source"].items())), "",
              "Repairs by category: " + (", ".join(f"{k} {v}" for k, v in sorted(s["repairs_by_category"].items())) or "none"), "",
              "Unresolved by issue: " + (", ".join(f"{k} {v}" for k, v in sorted(s["unresolved_by_issue"].items(), key=lambda x: str(x[0]))) or "none"), "",
              f"Variants: {s['variants']['total']} on cards with a validated image; {s['variants']['exact_image']} are the card's only "
              f"listed variant (the image is that printing); {s['variants']['base_reference']} share one image across editions/finishes and are labelled "
              "\"Base-printing image; finish not shown\".", "",
              *([f"Edition stamp check (cards that list a 1st Edition variant): {dict(s['edition_stamp']['images'])}. "
                 f"{s['edition_stamp']['non_first_edition_variants_on_first_edition_images']} Unlimited/other variants share a "
                 "1st Edition image; the app says so on those cards.", ""] if s.get("edition_stamp", {}).get("images") else []),
              f"Sets with gaps (top 40 of {len(s['sets_with_gaps'])}; full list in `image_coverage.json`, every card in "
              f"`image_unresolved_{lang}.csv`):", "", "| set | serie | cards | unresolved | repaired | fallback |", "|---|---|---:|---:|---:|---:|"]
        for g in s["sets_with_gaps"][:40]:
            L.append(f"| {g['id']} {g['name']} | {g['serie']} | {g['cards']} | {g['unresolved']} | {g['repaired']} | {g['fallback']} |")
        L.append("")
    open(os.path.join(ROOT, "docs", "reports", "image_coverage.md"), "w", encoding="utf-8").write("\n".join(L))

# ───────────── database registry ─────────────

def upsert_registry(langs):
    if not db_url():
        log("image-repair: SUPABASE_DB_URL not set; manifest written to files only"); return
    from .common import connect
    conn = connect()
    refs = _official_refs()
    with conn.cursor() as cur:
        for lang in langs:
            for line in open(os.path.join(ROOT, "data", "images", f"manifest_{lang}.jsonl"), encoding="utf-8"):
                r = json.loads(line)
                b = _bucket(r, refs)
                ev = r.get("evidence")
                cur.execute("""insert into image_registry (card_id, lang, state, source, source_record_id, original_url, ext, has_high,
                                 width, height, mime, bytes, sha256, dhash, match, issue, detail, repair_category, checked_at,
                                 bucket, evidence, source_page, permission_basis, next_action)
                               values (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s)
                               on conflict (card_id) do update set state=excluded.state, source=excluded.source,
                                 bucket=excluded.bucket, evidence=excluded.evidence, source_page=excluded.source_page,
                                 permission_basis=excluded.permission_basis, next_action=excluded.next_action,
                                 source_record_id=excluded.source_record_id, original_url=excluded.original_url, ext=excluded.ext,
                                 has_high=excluded.has_high, width=excluded.width, height=excluded.height, mime=excluded.mime,
                                 bytes=excluded.bytes, sha256=excluded.sha256, dhash=excluded.dhash, match=excluded.match,
                                 issue=excluded.issue, detail=excluded.detail, repair_category=excluded.repair_category,
                                 checked_at=excluded.checked_at, updated_at=now()
                               where image_registry.source is distinct from 'manual' or excluded.source = 'manual'""",
                            (r["key"], lang, r["state"], r.get("source"), r.get("source_id"), r.get("url"), r.get("ext"),
                             bool(r.get("high", 1)), r.get("w"), r.get("h"), r.get("mime"), r.get("bytes"), r.get("sha"),
                             r.get("dhash"), r.get("match"), r.get("issue"), r.get("detail"), r.get("category"), r.get("checked"),
                             b, json.dumps(ev, ensure_ascii=False) if ev else None, (ev or {}).get("cc_page") or refs.get(r["key"]),
                             PERMISSION.get(r.get("source")) if r["state"] == "ok" else None, NEXT_ACTION.get(b)))
        # Only a validated image reaches the catalog; a candidate awaiting review or a rejected one never does.
        cur.execute("""update catalog_cards c set
                         image_base = case when r.state = 'ok' then r.original_url else c.image_base end,
                         image_source = case when r.state <> 'ok' then c.image_source
                                             when r.source = 'pokemontcg' then 'pokemontcg-data' else r.source end,
                         image_status = case when r.state = 'ok' then 'ok' else 'failed' end, image_note = r.issue
                       from image_registry r where r.card_id = c.id
                         and ((r.state = 'ok' and c.image_base is distinct from r.original_url) or c.image_status is distinct from
                              case when r.state = 'ok' then 'ok' else 'failed' end)""")
    conn.commit()
    log("image-repair: image_registry updated")

def write_and_publish(db, langs):
    row = db.execute("select v from meta where k='before'").fetchone()
    s = write_outputs(db, langs, json.loads(row[0]) if row else None)
    for lang, v in s["langs"].items():
        log(f"image-repair: {lang} eligible {v['eligible_cards']} validated {v['validated']} unresolved {v['unresolved']} review {v.get('awaiting_review', 0)} suspect {v['suspect']}")
    upsert_registry(langs)
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a") as f:
            f.write(open(os.path.join(ROOT, "docs", "reports", "image_coverage.md"), encoding="utf-8").read())

# ───────────── main ─────────────

def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--state", default=os.path.join(ROOT, ".cache", "image_state.sqlite"))
    ap.add_argument("--langs", default="en,ja")
    ap.add_argument("--sets", default="")
    ap.add_argument("--keys", default="", help="comma-separated card keys to force-check")
    ap.add_argument("--recheck-days", type=float, default=30)
    ap.add_argument("--retry-days", type=float, default=7)
    ap.add_argument("--rps", type=float, default=12)
    ap.add_argument("--workers", type=int, default=8)
    ap.add_argument("--max-minutes", type=float, default=50)
    ap.add_argument("--details", action="store_true", help="fetch card details (variants) for new cards")
    ap.add_argument("--ptcg", default=os.environ.get("PTCG_DATA"), help="pokemon-tcg-data checkout for English fallbacks")
    ap.add_argument("--write-outputs", action="store_true")
    ap.add_argument("--outputs-only", action="store_true", help="skip checks; rewrite manifest, app files and reports from the state")
    ap.add_argument("--set-before", default="", help="JSON of pre-repair coverage per language, kept in the state for reports")
    ap.add_argument("--fail-on-new-unresolved", action="store_true")
    ap.add_argument("--cardcorpus", default=os.environ.get("CARDCORPUS_V1"),
                    help="CardCorpus dataset v1 directory (a checkout), or 'live' to read pokemon.cardcorpus.com")
    ap.add_argument("--identity-limit", type=int, default=4000, help="max TCGdex detail fetches for identity checks per run")
    a = ap.parse_args(argv)
    langs = [l for l in a.langs.split(",") if l]
    deadline = time.monotonic() + a.max_minutes * 60
    db = open_state(a.state)
    seeded = seed_from_manifest(db, langs)
    if seeded: log(f"image-repair: seeded {seeded} records from the committed manifest")
    if a.set_before:
        db.execute("insert or replace into meta values ('before', ?)", (json.dumps(json.loads(a.set_before)),)); db.commit()
    if a.outputs_only:
        write_and_publish(db, langs); return
    net = Net(a.rps)
    only = set(s for s in a.sets.split(",") if s)
    set_details = enumerate_catalog(db, net, langs, only)
    if a.details:
        fetch_details(db, net, langs, a.workers, deadline - 600)
    fallback = None
    if "en" in langs and a.ptcg:
        fallback = FallbackIndex(a.ptcg, json.load(open(os.path.join(ROOT, "data", "curation", "image_set_map.json"))))
    set_info = {}
    for (lang, sid), d in set_details.items():
        set_info[(lang, sid)] = d
    corrections = load_corrections()

    now = time.time()
    def due(row) -> bool:
        key, state, checked = row
        if key in forced: return True
        if state is None: return True
        if key in corrections: return True
        if not checked: return True
        age = (now - datetime.strptime(checked, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc).timestamp()) / 86400
        return age >= (a.recheck_days if state == "ok" else a.retry_days)
    forced = set(k for k in a.keys.split(",") if k)
    known_before = {k for (k,) in db.execute("select key from manifest")}
    q = f"""select c.key, m.state, m.checked_at from cards c join sets s on s.lang=c.lang and s.set_id=c.set_id
            left join manifest m on m.key=c.key where s.physical=1 and c.lang in ({','.join('?'*len(langs))})
            {"and c.set_id in (" + ",".join("?"*len(only)) + ")" if only else ""} order by m.checked_at is not null, m.checked_at, c.key"""
    rows = db.execute(q, [*langs, *only]).fetchall()
    todo = [r[0] for r in rows if due(r)]
    # Cap the run at what the rate limit allows inside the time budget (about 3 requests per card).
    cap = int(max(0, deadline - time.monotonic() - 300) * a.rps / 3)
    log(f"image-repair: {len(rows)} eligible cards, {len(todo)} due, checking up to {cap} this run")
    todo = todo[:cap]

    def card_dict(key):
        r = db.execute("select key, lang, set_id, serie, local_id, name, api_image from cards where key=?", (key,)).fetchone()
        return dict(zip(["key", "lang", "set_id", "serie", "local_id", "name", "api_image"], r))
    def prev_dict(key):
        r = db.execute("select state, source, source_id, url, ext, high, w, h, mime, bytes, sha, dhash, match, category, fails from manifest where key=?", (key,)).fetchone()
        return dict(zip(["state", "source", "source_id", "url", "ext", "high", "w", "h", "mime", "bytes", "sha", "dhash", "match", "category", "fails"], r)) if r else None
    work = []
    for key in todo:
        c = card_dict(key)
        si = set_info.get((c["lang"], c["set_id"]))
        if c["lang"] == "en" and fallback is not None and si is None:
            si = api_json(net, f"{TCGDEX}/en/sets/{urllib.parse.quote(c['set_id'])}")
            set_info[(c["lang"], c["set_id"])] = si
        work.append((c, prev_dict(key), si))

    cc_assess = None
    if a.cardcorpus:
        cc = ccmod.CardCorpus(None if a.cardcorpus == "live" else a.cardcorpus, fetch=lambda u: api_json(net, u))
        need = [c["key"] for c, p, _ in work if not (p and p.get("state") == "ok")]
        fetch_identity(db, net, need[:a.identity_limit], a.workers, deadline - 900)
        cc_assess = make_cc_assess(db, cc)
        log(f"image-repair: CardCorpus crosswalk loaded ({sum(len(v) for v in cc.crosswalk.values())} TCGdex ids)")

    def run_one(item):
        c, p, si = item
        if time.monotonic() > deadline: return None
        return resolve(net, c, p, corrections, fallback, si, cc_assess)
    n = transient_n = 0
    lock = threading.Lock()
    with ThreadPoolExecutor(a.workers) as ex:
        for rec in ex.map(run_one, work):
            if rec is None: continue
            n += 1
            if rec.get("issue") in ("recheck_transient", "deferred"): transient_n += 1
            with lock:
                for u, res, http in rec.pop("attempts"):
                    db.execute("insert into attempts values (?,?,?,?,?)", (rec["key"], u, res, http, rec["checked_at"]))
                old = db.execute("select first_ok_at, sha, depicts, stamp_score from manifest where key=?", (rec["key"],)).fetchone()
                keep_depicts = old and old[1] and old[1] == rec.get("sha") and not rec.get("depicts")
                first_ok = (old[0] if old and old[0] else (rec["checked_at"] if rec.get("state") == "ok" else None))
                db.execute("""insert or replace into manifest(key,state,source,source_id,url,ext,high,w,h,mime,bytes,sha,dhash,match,
                              issue,detail,category,fails,checked_at,first_ok_at,depicts,stamp_score,evidence) values (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)""",
                           (rec["key"], rec.get("state"), rec.get("source"), rec.get("source_id"), rec.get("url"), rec.get("ext"),
                            rec.get("high"), rec.get("w"), rec.get("h"), rec.get("mime"), rec.get("bytes"), rec.get("sha"),
                            rec.get("dhash"), rec.get("match"), rec.get("issue"), rec.get("detail"), rec.get("category"),
                            rec.get("fails", 0), rec["checked_at"], first_ok,
                            rec.get("depicts") or (old[2] if keep_depicts else None), old[3] if keep_depicts else None,
                            json.dumps(rec["evidence"], ensure_ascii=False) if rec.get("evidence") else None))
                if n % 200 == 0:
                    db.commit(); log(f"image-repair: checked {n}/{len(work)} ({net.count} requests)")
                    if n >= 400 and transient_n / n > 0.5:
                        db.commit(); raise SystemExit("image-repair: most checks are failing transiently (source outage); stopping without further changes")
    db.commit()
    flagged = mark_duplicates(db)
    forced.clear(); remaining = sum(1 for r in db.execute(q, [*langs, *only]).fetchall() if due(r))
    log(f"image-repair: checked {n} cards with {net.count} requests; {flagged} suspected duplicates; {remaining} still due")
    db.execute("insert or replace into meta values ('last_run', ?)", (utcnow(),)); db.commit()
    if a.write_outputs:
        write_and_publish(db, langs)
    new_bad = [k for k in todo if k not in known_before and
               (db.execute("select state from manifest where key=?", (k,)).fetchone() or ["?"])[0] != "ok"]
    if new_bad:
        msg = f"{len(new_bad)} newly cataloged cards have no validated image (they stay visible with their issue): {', '.join(new_bad[:20])}"
        print(f"::warning title=New cards without images::{msg}")
        if a.fail_on_new_unresolved:
            raise SystemExit(msg)

if __name__ == "__main__":
    main()
