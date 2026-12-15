"""ja-refs: map Japanese catalog cards to their page in the official card database (pokemon-card.com).

    python -m pa_sync ja-refs --ptcgdb <PTCG-database checkout> [--state .cache/image_state.sqlite]

Uses PTCG-database (github.com/type-null/PTCG-database, MIT code; metadata scraped from the official site)
for the official card id. A card is linked only when set code + number + normalised name match exactly one
official record; ambiguous matches (several printings share them) are left unlinked rather than guessed.

These are reference links, not an image source: pokemon-card.com states that reproduction of its images
is not permitted, so the app opens the official page instead of embedding its picture.
Writes PocketArchive/Resources/ja_official_refs.json and docs/reports/ja_official_refs.json.
"""
from __future__ import annotations
import argparse, glob, json, os, re, sqlite3, unicodedata
from collections import defaultdict, Counter

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
PAGE = "https://www.pokemon-card.com/card-search/details.php/card/{}"

def norm_name(s: str) -> str:
    return re.sub(r"\s+", "", unicodedata.normalize("NFKC", s or ""))

def norm_num(s: str) -> str:
    s = (s or "").strip()
    m = re.fullmatch(r"0*(\d+)", s)
    return str(int(m.group(1))) if m else s.upper()

def build(ptcgdb: str, cards: list[tuple[str, str, str, str]]):
    idx = defaultdict(set)
    for f in glob.glob(os.path.join(ptcgdb, "data_jp", "*", "*.json")):
        d = json.load(open(f, encoding="utf-8"))
        if d.get("jp_id") and d.get("set_name"):
            idx[(d["set_name"], norm_num(d.get("number")), norm_name(d.get("name")))].add(int(d["jp_id"]))
    refs, stats, per_set = {}, Counter(), defaultdict(Counter)
    for key, set_id, local_id, name in cards:
        ids = idx.get((set_id, norm_num(local_id), norm_name(name)), set())
        r = "linked" if len(ids) == 1 else "ambiguous" if ids else "no_official_record"
        if r == "linked": refs[key] = next(iter(ids))
        stats[r] += 1; per_set[set_id][r] += 1
    return refs, stats, per_set

def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--ptcgdb", required=True)
    ap.add_argument("--state", default=os.path.join(ROOT, ".cache", "image_state.sqlite"))
    a = ap.parse_args(argv)
    db = sqlite3.connect(a.state)
    cards = db.execute("""select c.key, c.set_id, c.local_id, c.name from cards c join sets s on s.lang=c.lang and s.set_id=c.set_id
                          where c.lang='ja' and s.physical=1""").fetchall()
    refs, stats, per_set = build(a.ptcgdb, cards)
    json.dump({"page": PAGE, "ids": dict(sorted(refs.items()))},
              open(os.path.join(ROOT, "PocketArchive", "Resources", "ja_official_refs.json"), "w"), separators=(",", ":"))
    json.dump({"cards": len(cards), **stats, "per_set": {k: dict(v) for k, v in sorted(per_set.items())}},
              open(os.path.join(ROOT, "docs", "reports", "ja_official_refs.json"), "w"), indent=1)
    print(json.dumps({"cards": len(cards), **stats}))

if __name__ == "__main__":
    main()
