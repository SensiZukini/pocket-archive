"""Builds the app's bundled curated data from the CardCorpus dataset (CC BY 4.0, cardcorpus.com).

Everything written here is copied from a named field of the dataset, keyed by our stable card keys
("en/base1-4", "ja/ADV1-001") through CardCorpus's own TCGdex crosswalk (`v1/ids/tcgdex.json`).
Nothing is inferred from names or image similarity:

- names:      Japanese card -> CardCorpus `englishName` (its curated English name for that card).
- artwork:    card -> CardCorpus `painting.id`. Cards share an artwork identity only when CardCorpus
              lists them as prints of the same painting; a card without a painting is its own artwork.
- printings:  card -> the catalog's own variant keys (TCGdex `variants_detailed`, from the image
              state), so binders can list every documented printing without inventing combinations.
- pieces:     LEGEND / V-UNION cards printed as one picture split over several cards, in CardCorpus's
              reading order (`pieces`). These are the app's verified connecting-art groups.
- set assets: TCGdex set -> CardCorpus set logo/symbol picture ids, where every mapped card of the set
              points at one CardCorpus set.
- artists:    illustrator credit -> CardCorpus canonical artist id, and a representative credited card.

Usage: python -m pa_sync curated --cardcorpus <dataset>/v1 --state ../.cache/image_state.sqlite
"""
from __future__ import annotations

import argparse
import collections
import json
import os
import sqlite3
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
RES = os.path.join(ROOT, "PocketArchive", "Resources")
ATTRIBUTION = "Card data from CardCorpus (cardcorpus.com), CC BY 4.0"


def _load(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def _write(name, obj):
    path = os.path.join(RES, name)
    with open(path, "w", encoding="utf-8") as f:
        json.dump(obj, f, ensure_ascii=False, separators=(",", ":"), sort_keys=True)
    return path


def build(cc_root: str, state_path: str, out=print):
    xw = _load(os.path.join(cc_root, "ids", "tcgdex.json"))["cards"]
    db = sqlite3.connect(state_path)
    cards = {r[0]: {"lang": r[1], "set": r[2], "local": r[3], "name": r[4], "variants": json.loads(r[5] or "[]")}
             for r in db.execute("select key, lang, set_id, local_id, name, variants from cards")}

    # card key -> CardCorpus pointer; CardCorpus pointer -> card key
    ptr = {}
    for lang in ("en", "ja"):
        for tid, p in xw.get(lang, {}).items():
            p = p if isinstance(p, dict) else p[0]
            key = f"{lang}/{tid}"
            if key in cards:
                ptr[key] = (p["set"], p["id"])
    back = {v: k for k, v in ptr.items()}
    by_set = collections.defaultdict(dict)
    for key, (s, c) in ptr.items():
        by_set[s][c] = key

    names, artwork, pieces_raw, artist_cards = {}, {}, {}, collections.defaultdict(list)
    cc_set_of_tcg = collections.defaultdict(collections.Counter)
    set_meta = {}
    for s_id, members in by_set.items():
        try:
            sf = _load(os.path.join(cc_root, "sets", f"{s_id}.json"))
        except FileNotFoundError:
            continue
        set_meta[s_id] = {"logo": sf.get("logo"), "symbol": sf.get("symbol"), "name": sf.get("name"),
                          "englishName": sf.get("englishName")}
        for c in sf.get("cards", []):
            key = members.get(c["id"])
            if not key:
                continue
            cc_set_of_tcg[(cards[key]["lang"], cards[key]["set"])][s_id] += 1
            if key.startswith("ja/") and c.get("englishName"):
                names[key] = c["englishName"]
            if c.get("painting", {}).get("id"):
                artwork[key] = c["painting"]["id"]
            if c.get("pieces"):
                p = c["pieces"]
                group = tuple(back.get((q["set"], q["id"])) for q in p["cards"])
                if all(group):
                    pieces_raw[group] = {"format": p["format"], "cards": list(group)}
            pic = (c.get("picture") or {}).get("front", {}).get("image")
            arts = c.get("artists") or []
            if pic and len(arts) == 1:
                artist_cards[arts[0]["id"]].append((c.get("released", {}).get("sort", "9"), c.get("cardType") == "pokemon", key, pic))

    # Artwork: keep only paintings with at least two cards in our catalog (the rest are unique anyway).
    count = collections.Counter(artwork.values())
    artwork = {k: v for k, v in artwork.items() if count[v] > 1}

    # Printings: compact vocabulary of variant keys.
    vocab, index, printings = [], {}, {}
    for key, c in cards.items():
        ids = []
        for v in c["variants"]:
            if v not in index:
                index[v] = len(vocab)
                vocab.append(v)
            ids.append(index[v])
        if ids:
            printings[key] = ids

    # Connecting art groups (pieces): LEGEND top/bottom = 1 column x 2 rows; V-UNION = 2 x 2.
    groups = []
    for grp in sorted(pieces_raw.values(), key=lambda g: g["cards"][0]):
        fmt = grp["format"]
        n = len(grp["cards"])
        # Pocket arrangement for portrait pockets. A LEGEND's halves are printed sideways: sleeved side by
        # side (top half left), the spread is read turned 90 degrees clockwise (checked on composites).
        cols, rows = (n, 1) if fmt == "legend" else (2, (n + 1) // 2)
        first = cards[grp["cards"][0]]
        gid = "pieces-" + grp["cards"][0].replace("/", "-")
        groups.append({
            "id": gid, "type": "adjoining", "format": fmt,
            "title": first["name"] if first["lang"] == "en" else names.get(grp["cards"][0], first["name"]),
            "lang": first["lang"], "set": first["set"], "columns": cols, "rows": rows,
            "rotation": 90 if fmt == "legend" else 0,
            "cards": [{"key": k, "col": i % cols, "row": i // cols} for i, k in enumerate(grp["cards"])],
            "evidence": f"CardCorpus `pieces` ({fmt}, reading order) on {ptr[grp['cards'][0]][0]}",
            "status": "verified-source",
        })

    # Set assets: only when every mapped card of the TCGdex set points to one CardCorpus set.
    set_assets = {}
    for (lang, tset), counter in cc_set_of_tcg.items():
        if len(counter) != 1:
            continue
        s_id = next(iter(counter))
        m = set_meta.get(s_id, {})
        if m.get("logo") or m.get("symbol"):
            set_assets[f"{lang}/{tset}"] = {k: v for k, v in (("logo", m.get("logo")), ("symbol", m.get("symbol")), ("cc", s_id)) if v}

    # Sets with no mapped cards: match the TCGdex set id to a CardCorpus set's printed code, exactly and uniquely.
    for lang, catalog in (("en", "english"), ("ja", "japanese")):
        try:
            cc_sets = _load(os.path.join(cc_root, "sets", f"{catalog}.json"))["sets"]
        except FileNotFoundError:
            continue
        by_code = collections.defaultdict(set)
        for cs in cc_sets:
            for code in {cs.get("code"), cs.get("printedCode")} - {None}:
                by_code[str(code).lower()].add(cs["id"])
        meta_by_id = {cs["id"]: cs for cs in cc_sets}
        for (set_id,) in db.execute("select set_id from sets where lang = ?", (lang,)):
            k = f"{lang}/{set_id}"
            ids = by_code.get(set_id.lower(), set())
            if k in set_assets or (lang, set_id) in cc_set_of_tcg or len(ids) != 1:
                continue
            m = meta_by_id[next(iter(ids))]
            if m.get("logo") or m.get("symbol"):
                set_assets[k] = {x: y for x, y in (("logo", m.get("logo")), ("symbol", m.get("symbol")), ("cc", m["id"]), ("matched", "set code")) if y}

    # Artists: canonical id, credited spelling(s) and a deterministic representative (earliest release,
    # Pokemon cards preferred because their illustration fills the art box).
    artists_file = _load(os.path.join(cc_root, "artists.json"))["artists"]
    artist_names = {a["id"]: a["name"] for a in artists_file}
    artist_reps = {}
    for aid, lst in artist_cards.items():
        lst.sort(key=lambda t: (not t[1], t[0], t[2]))
        _, _, key, pic = lst[0]
        artist_reps[aid] = {"name": artist_names.get(aid, aid), "key": key, "picture": pic, "cards": len(lst)}

    meta = {"attribution": ATTRIBUTION, "source": "CardCorpus dataset v1", "built_from": os.path.basename(os.path.dirname(cc_root.rstrip("/")))}
    _write("curated_names.json", {"meta": {**meta, "field": "englishName", "note": "Curated English name per Japanese card. Not a machine translation."}, "names": names})
    _write("artwork_index.json", {"meta": {**meta, "field": "painting.id", "note": "Cards share an artwork only when CardCorpus lists them as prints of one painting."}, "artwork": artwork})
    _write("printings.json", {"meta": {"source": "TCGdex variants_detailed via the image-repair state", "note": "Only combinations the catalog lists."}, "vocab": vocab, "cards": printings})
    _write("connecting_art.json", {"meta": {**meta, "field": "pieces", "note": "Only cards printed as one picture split over several cards. Narrative or similar-looking groups are not included."}, "groups": groups})
    series_sets = collections.defaultdict(list)
    for lang, set_id, serie in db.execute("select lang, set_id, serie from sets where physical = 1 order by rowid"):
        series_sets[f"{lang}/{serie}"].append(set_id)
    _write("set_assets.json", {"meta": {**meta, "field": "sets[].logo, sets[].symbol"}, "sets": set_assets, "series": series_sets})
    logo_report(set_assets, series_sets, out)
    # Reviewed curation copied into the app bundle, checked against the catalog keys.
    cur = os.path.join(ROOT, "data", "curation")
    corr = {k: v for k, v in _load(os.path.join(cur, "catalog_corrections.json")).items() if not k.startswith("_")}
    missing = [k for k in corr if k not in cards]
    if missing:
        raise SystemExit(f"catalog_corrections.json names unknown cards: {missing}")
    _write("catalog_corrections.json", {"meta": {"note": "Verified corrections; original values kept."}, "cards": corr})
    cameos = _load(os.path.join(cur, "cameos.json"))["records"]
    bad = [r["card"] for r in cameos if r["card"] not in cards or r.get("status") != "verified"]
    if bad:
        raise SystemExit(f"cameos.json has unknown or unverified cards: {bad}")
    for r in cameos:
        r["prints"] = sorted(k for k, a in artwork.items() if a == r["artwork"]) or [r["card"]]
    _write("cameos.json", {"meta": {"note": "Verified by reviewing the full card image. Coverage is partial."}, "records": cameos})
    out(f"corrections {len(corr)}; cameo records {len(cameos)} on {len({r['artwork'] for r in cameos})} artworks")

    _write("artist_reps.json", {"meta": {**meta, "field": "cards[].artists (single credit), picture.front"}, "artists": artist_reps})

    out(f"names {len(names)} / ja cards {sum(1 for k in cards if k.startswith('ja/'))}")
    out(f"artwork shared {len(artwork)} cards in {len(set(artwork.values()))} paintings")
    out(f"printings {len(printings)} cards, vocab {len(vocab)}")
    out(f"connecting groups {len(groups)} ({collections.Counter(g['format'] for g in groups)})")
    out(f"set assets {len(set_assets)}; artist reps {len(artist_reps)}")
    return {"names": len(names), "artwork": len(artwork), "groups": len(groups), "sets": len(set_assets), "artists": len(artist_reps)}


def logo_report(set_assets, series_sets, out=print):
    """docs/reports/logo_assets.md: which sets show an official logo and from where, and which use the
    intentional fallback (set symbol, or a plain title for products without either). Fetches the TCGdex
    set and series lists (public API) to see which logos TCGdex itself supplies."""
    import urllib.request
    def get(path):
        req = urllib.request.Request("https://api.tcgdex.net/v2" + path, headers={"User-Agent": "pocket-archive-curated"})
        return json.load(urllib.request.urlopen(req, timeout=60))
    rows, totals = [], {}
    for lang in ("en", "ja"):
        try:
            tsets = {x["id"]: x for x in get(f"/{lang}/sets")}
            tseries = {x["id"]: x for x in get(f"/{lang}/series")}
        except Exception as e:  # network trouble: report what we know
            out(f"logo report: TCGdex list unavailable ({e})"); tsets, tseries = {}, {}
        t = collections.Counter()
        for skey, ids in series_sets.items():
            if not skey.startswith(lang + "/"):
                continue
            serie = skey.split("/", 1)[1]
            t["series"] += 1
            t["series_logo_tcgdex" if (tseries.get(serie) or {}).get("logo") else "series_fallback"] += 1
            for sid in ids:
                a = set_assets.get(f"{lang}/{sid}", {})
                if (tsets.get(sid) or {}).get("logo"):
                    kind = "tcgdex logo"
                elif a.get("logo"):
                    kind = "cardcorpus logo"
                elif a.get("symbol"):
                    kind = "fallback: set symbol"
                else:
                    kind = "fallback: title only"
                t[kind] += 1
                if kind.startswith("fallback"):
                    rows.append((lang, serie, sid, (tsets.get(sid) or {}).get("name", sid), kind))
        totals[lang] = t
    lines = ["# Series and set logo assets", "",
             "Generated by `python -m pa_sync curated`. Official logos come from TCGdex or, where TCGdex has none, from",
             "CardCorpus's set record (mapped only when every card of the set points at one CardCorpus set).",
             "Fallbacks are deliberate treatments, counted separately and never as recovered official logos.", "",
             "| | English | Japanese |", "|---|---:|---:|"]
    for k in ("series", "series_logo_tcgdex", "series_fallback", "tcgdex logo", "cardcorpus logo", "fallback: set symbol", "fallback: title only"):
        lines.append(f"| {k} | {totals.get('en', {}).get(k, 0)} | {totals.get('ja', {}).get(k, 0)} |")
    lines += ["", "Series without an official series logo show a strip of their own sets' logos (labelled as set logos), never one",
              "unrelated expansion's logo standing in for the era.", "", "## Sets using a fallback", "",
              "| lang | series | set | name | treatment |", "|---|---|---|---|---|"]
    lines += [f"| {a} | {b} | {c} | {d} | {e} |" for a, b, c, d, e in rows]
    path = os.path.join(ROOT, "docs", "reports", "logo_assets.md")
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    out(f"logo report: {dict(totals.get('en', {}))} | {dict(totals.get('ja', {}))}")


def main(argv=None):
    ap = argparse.ArgumentParser(prog="pa_sync curated")
    ap.add_argument("--cardcorpus", required=True, help="path to the dataset's v1 folder")
    ap.add_argument("--state", default=os.path.join(ROOT, ".cache", "image_state.sqlite"))
    a = ap.parse_args(argv)
    build(a.cardcorpus, a.state)


if __name__ == "__main__":
    main(sys.argv[1:])
