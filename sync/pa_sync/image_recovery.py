"""image-recovery: before/after report between two versions of the committed image manifest.

    python -m pa_sync image-recovery --before <git ref> [--after-dir <repo root>]

Compares data/images/manifest_{en,ja}.jsonl at a git ref (before) with the working tree (after) and writes
docs/reports/image_recovery.{md,json}: counts by language, era and set, newly validated images per source,
and how each recovered card was resolved. Each card has exactly one manifest record, so a recovery is
credited to exactly one source (no double counting across sources).
"""
from __future__ import annotations
import argparse, json, os, subprocess
from collections import Counter, defaultdict

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

def load_at(ref: str | None, lang: str) -> dict:
    rel = f"data/images/manifest_{lang}.jsonl"
    if ref:
        text = subprocess.run(["git", "-C", ROOT, "show", f"{ref}:{rel}"], capture_output=True, text=True, check=True).stdout
    else:
        text = open(os.path.join(ROOT, rel), encoding="utf-8").read()
    return {r["key"]: r for r in (json.loads(l) for l in text.splitlines() if l.strip())}

def serie_of() -> dict:
    p = os.path.join(ROOT, "docs", "reports", "image_coverage.json")
    out = {}
    for lang, s in json.load(open(p, encoding="utf-8"))["langs"].items():
        for sid, (name, serie) in (s.get("set_names") or {}).items():
            out[(lang, sid)] = (serie or "?", name or "")
    return out

def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--before", required=True, help="git ref of the manifest before this repair")
    a = ap.parse_args(argv)
    series = serie_of()
    report = {"before_ref": a.before, "langs": {}}
    L = ["# Image recovery: before and after", "",
         f"Before = committed manifest at `{a.before}`; after = this manifest. Every \"after\" image was downloaded "
         "and decoded by the image-repair job and its identity checked; each card is credited to one source only.", ""]
    for lang in ("en", "ja"):
        before, after = load_at(a.before, lang), load_at(None, lang)
        keys = set(before) | set(after)
        b_ok = {k for k in keys if before.get(k, {}).get("state") == "ok"}
        a_ok = {k for k in keys if after.get(k, {}).get("state") == "ok"}
        new = a_ok - b_ok
        lost = b_ok - a_ok
        by_src = Counter(after[k]["source"] for k in new)
        by_rule = Counter((after[k].get("evidence") or {}).get("rule") or after[k]["source"] for k in new)
        states = Counter(after[k]["state"] for k in keys if k in after)
        per = defaultdict(lambda: Counter())
        for k in keys:
            r = after.get(k) or before.get(k)
            sid = r.get("set") or k.split("/", 1)[1].rsplit("-", 1)[0]
            c = per[sid]; c["cards"] += 1
            c["before"] += k in b_ok; c["after"] += k in a_ok; c["review"] += after.get(k, {}).get("state") == "review"
        era = defaultdict(Counter)
        for sid, c in per.items():
            era[series.get((lang, sid), ("?", ""))[0]].update(c)
        names = sum(1 for k in new if (after[k].get("evidence") or {}).get("name_correction"))
        report["langs"][lang] = {"cards": len(keys), "before_ok": len(b_ok), "after_ok": len(a_ok), "recovered": len(new),
                                 "lost": sorted(lost), "recovered_by_source": dict(by_src), "recovered_by_rule": dict(by_rule),
                                 "after_states": dict(states), "name_corrections": names,
                                 "by_era": {e: dict(c) for e, c in sorted(era.items())},
                                 "by_set": {s: dict(c) for s, c in sorted(per.items()) if c["before"] != c["after"] or c["after"] < c["cards"]}}
        t = report["langs"][lang]
        L += [f"## {'English' if lang == 'en' else 'Japanese'}", "",
              "| | cards |", "|---|---:|",
              f"| Physical cards | {t['cards']} |", f"| Validated image before | {t['before_ok']} |",
              f"| Validated image after | {t['after_ok']} |", f"| Newly recovered | {t['recovered']} |",
              f"| Previously valid, now not | {len(lost)} |",
              f"| Candidate awaiting identity review (not shown) | {states.get('review', 0)} |",
              f"| Still unresolved | {states.get('unresolved', 0) + states.get('suspect', 0)} |", "",
              "Recovered by source: " + ", ".join(f"{k} {v}" for k, v in sorted(by_src.items())), "",
              "Recovered by identity rule (see `sync/pa_sync/cardcorpus.py`): " + ", ".join(f"{k} {v}" for k, v in sorted(by_rule.items(), key=str)), "",
              f"Catalog names corrected to the printed name (original kept; evidence in the manifest): {names}", "",
              "| era | cards | before | after | in review |", "|---|---:|---:|---:|---:|",
              *[f"| {e} | {c['cards']} | {c['before']} | {c['after']} | {c['review']} |" for e, c in sorted(era.items())], "",
              "| set | cards | before | after | in review |", "|---|---:|---:|---:|---:|",
              *[f"| {s} {series.get((lang, s), ('', ''))[1]} | {c['cards']} | {c['before']} | {c['after']} | {c['review']} |"
                for s, c in sorted(per.items()) if c["before"] != c["after"] or c["after"] < c["cards"]], ""]
    json.dump(report, open(os.path.join(ROOT, "docs", "reports", "image_recovery.json"), "w", encoding="utf-8"), indent=1, ensure_ascii=False)
    open(os.path.join(ROOT, "docs", "reports", "image_recovery.md"), "w", encoding="utf-8").write("\n".join(L))
    for lang, t in report["langs"].items():
        print(f"{lang}: {t['before_ok']} -> {t['after_ok']} (+{t['recovered']}, lost {len(t['lost'])}) states {t['after_states']}")

if __name__ == "__main__":
    main()
