"""Detect the English "EDITION 1" stamp in a card image (WotC-era 1st Edition printings).

TCGdex supplies one image per printing, and for several WotC sets that image is a 1st Edition scan. A card
whose catalog lists both 1st Edition and Unlimited variants must then say which one is pictured, instead of
silently showing a 1st Edition stamp on an Unlimited copy. The detector is template matching (normalised
cross-correlation, several scales) against a stamp cut from a real 1st Edition scan; results are recorded in
the manifest as `depicts` and verified visually on samples (see docs/reports/image_coverage.md).

    python -m pa_sync edition-stamp --state <image_state.sqlite> [--sets base1,base2,...]
"""
from __future__ import annotations
import argparse, io, json, os, sqlite3
from concurrent.futures import ThreadPoolExecutor

from .common import http_get, log
from .image_urls import card_image_url

TEMPLATE_SOURCE = ("https://assets.tcgdex.net/en/base/base1/69/high.png", (33, 442, 78, 474))  # Weedle, 1st Edition
STAMPED, CLEAR = 0.75, 0.60   # measured: stamped scans 0.84-1.0, unstamped 0.50-0.55
SCALES = (0.8, 0.9, 1.0, 1.1, 1.2)

def _gray(body: bytes, width: int = 600):
    import numpy as np
    from PIL import Image
    im = Image.open(io.BytesIO(body)).convert("L")
    if im.width != width:
        im = im.resize((width, round(im.height * width / im.width)))
    return np.asarray(im)

def load_template():
    st, _, body = http_get(TEMPLATE_SOURCE[0], accept="image/*")
    if st != 200: raise RuntimeError("template image unavailable")
    g = _gray(body)
    x0, y0, x1, y1 = TEMPLATE_SOURCE[1]
    return g[y0:y1, x0:x1].copy()

def stamp_score(body: bytes, template) -> float:
    import cv2
    g = _gray(body)
    best = 0.0
    for s in SCALES:
        t = cv2.resize(template, None, fx=s, fy=s, interpolation=cv2.INTER_AREA)
        r = cv2.matchTemplate(g, t, cv2.TM_CCOEFF_NORMED)
        best = max(best, float(r.max()))
    return best

def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--state", required=True)
    ap.add_argument("--sets", default="", help="limit to these set ids (default: every EN set whose cards list a 1st Edition variant)")
    ap.add_argument("--workers", type=int, default=6)
    ap.add_argument("--all", action="store_true", help="re-score cards already scored (default: only new or changed images)")
    a = ap.parse_args(argv)
    db = sqlite3.connect(a.state, check_same_thread=False)
    cols = {r[1] for r in db.execute("pragma table_info(manifest)")}
    for c, t in (("depicts", "text"), ("stamp_score", "real")):
        if c not in cols: db.execute(f"alter table manifest add column {c} {t}")
    rows = db.execute("""select m.key, m.url, m.ext, m.source, c.set_id, c.variants from manifest m join cards c using(key)
                         where m.state='ok' and c.lang='en' and m.source <> 'cardcorpus'""" + ("" if a.all else " and m.depicts is null")).fetchall()
    only = set(s for s in a.sets.split(",") if s)
    todo = []
    for key, url, ext, src, sid, variants in rows:
        v = json.loads(variants or "[]")
        has_first = any(any(st.startswith("1st-edition") for st in k.split("|")[2].split(",")) or k == "firstEdition"
                        for k in v if k.count("|") >= 2 or k == "firstEdition")
        if (only and sid in only) or (not only and has_first):
            todo.append((key, url if src in ("pokemontcg", "manual") and "assets.tcgdex.net" not in url else card_image_url(url, "high", ext or "png")))
    template = load_template()
    log(f"edition-stamp: checking {len(todo)} cards with 1st Edition variants")
    def one(item):
        key, u = item
        st, _, body = http_get(u, accept="image/*", retries=2)
        return key, (stamp_score(body, template) if st == 200 else None)
    with ThreadPoolExecutor(a.workers) as ex:
        for key, score in ex.map(one, todo):
            if score is None: continue
            db.execute("update manifest set stamp_score=?, depicts=? where key=?",
                       (round(score, 3), "1st-edition" if score >= STAMPED else "no-1st-edition-stamp" if score <= CLEAR else "uncertain", key))
    db.commit()
    counts = dict(db.execute("select depicts, count(*) from manifest where depicts is not null group by 1").fetchall())
    log(f"edition-stamp: scored {len(todo)} new or changed images; totals {counts}")

if __name__ == "__main__":
    main()
