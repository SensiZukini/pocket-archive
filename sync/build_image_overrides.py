"""Build the app's bundled English image fallback table and the unresolved-image report.

  python3 sync/build_image_overrides.py --tcgdex-sets <sets_en.json> --ptcg <pokemon-tcg-data checkout>

--tcgdex-sets is a JSON list of TCGdex set details (as returned by /v2/en/sets/{id}); omit it to fetch live.
Writes PocketArchive/Resources/image_overrides.json and docs/reports/image_health_en.json.
"""
import argparse, json, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from pa_sync.images import FallbackIndex
from pa_sync.policy import classify_series
from pa_sync.common import get_json, TCGDEX, Budget

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--tcgdex-sets"); ap.add_argument("--ptcg", required=True)
    a = ap.parse_args()
    if a.tcgdex_sets:
        sets = json.load(open(a.tcgdex_sets))
    else:
        b = Budget(2000, 3600)
        sets = [get_json(f"{TCGDEX}/en/sets/{s['id']}", b) for s in get_json(f"{TCGDEX}/en/sets", b)]
        sets = [s for s in sets if s]
    idx = FallbackIndex(a.ptcg, json.load(open(os.path.join(ROOT, "data/curation/image_set_map.json"))))
    overrides, unresolved, excluded = {}, [], 0
    per_set = {}
    for s in sets:
        status, physical, _ = classify_series("en", s["serie"]["id"])
        if not physical:
            excluded += len(s.get("cards", [])); continue
        st = per_set.setdefault(s["id"], {"name": s["name"], "cards": len(s.get("cards", [])), "tcgdex": 0, "fallback": 0, "unresolved": 0})
        for c in s.get("cards", []):
            if c.get("image"):
                st["tcgdex"] += 1; continue
            url, why = idx.resolve(s, c["localId"], c["name"])
            key = f"en/{c['id']}"
            if url:
                overrides[key] = {"url": url, "provenance": why}; st["fallback"] += 1
            else:
                unresolved.append({"card": key, "set": s["id"], "setName": s["name"], "localId": c["localId"], "name": c["name"], "reason": why})
                st["unresolved"] += 1
    os.makedirs(os.path.join(ROOT, "docs/reports"), exist_ok=True)
    json.dump({k: v["url"] for k, v in sorted(overrides.items())},
              open(os.path.join(ROOT, "PocketArchive/Resources/image_overrides.json"), "w"), separators=(",", ":"))
    total = sum(v["cards"] for v in per_set.values())
    report = {"lang": "en", "physical_cards": total, "with_tcgdex_image": sum(v["tcgdex"] for v in per_set.values()),
              "resolved_by_fallback": len(overrides), "unresolved": len(unresolved), "digital_cards_excluded": excluded,
              "note": "Counts from TCGdex set listings; byte validation of every URL is done by the asset-audit job.",
              "sets_with_gaps": {k: v for k, v in per_set.items() if v["unresolved"] or v["fallback"]},
              "fallback_provenance": overrides, "unresolved_cards": unresolved}
    json.dump(report, open(os.path.join(ROOT, "docs/reports/image_health_en.json"), "w"), indent=1, ensure_ascii=False)
    print(json.dumps({k: report[k] for k in ["physical_cards", "with_tcgdex_image", "resolved_by_fallback", "unresolved", "digital_cards_excluded"]}))

if __name__ == "__main__":
    main()
