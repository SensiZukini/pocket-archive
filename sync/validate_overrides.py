"""Byte-validate every bundled fallback URL; drop failures from the app table and record them in the report."""
import json, os, sys
from concurrent.futures import ThreadPoolExecutor
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from pa_sync.images import validate_image
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
rp = os.path.join(ROOT, "docs/reports/image_health_en.json")
r = json.load(open(rp))
fp = r["fallback_provenance"]
with ThreadPoolExecutor(8) as ex:
    res = dict(zip(fp, ex.map(lambda k: validate_image(fp[k]["url"]), list(fp))))
bad = {k: v for k, v in res.items() if v["status"] != "ok"}
for k, v in res.items():
    fp[k]["validation"] = {x: v[x] for x in ("status", "width", "height", "bytes", "sha256", "failure")}
for k in bad:
    r["unresolved_cards"].append({"card": k, "reason": f"fallback URL failed validation: {bad[k]['status']} {bad[k]['failure']}"})
    fp.pop(k)
r["resolved_by_fallback"], r["unresolved"] = len(fp), len(r["unresolved_cards"])
json.dump(r, open(rp, "w"), indent=1, ensure_ascii=False)
json.dump({k: v["url"] for k, v in sorted(fp.items())}, open(os.path.join(ROOT, "PocketArchive/Resources/image_overrides.json"), "w"), separators=(",", ":"))
print("validated", len(res), "failed", len(bad), "kept", len(fp))
