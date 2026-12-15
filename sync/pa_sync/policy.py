"""Physical-card policy. Classification uses explicit source metadata (series id), never title keywords:
'ポケットモンスターカードゲーム' (Pocket Monsters Card Game) is the legitimate Japanese physical TCG."""
import json, os

_HERE = os.path.dirname(os.path.abspath(__file__))
_POLICY = os.path.join(_HERE, "..", "..", "data", "curation", "series_policy.json")

def load_policy() -> dict:
    with open(_POLICY) as f:
        return json.load(f)

def classify_series(lang: str, series_id: str, policy: dict | None = None) -> tuple[str, bool, str]:
    """Return (policy_status, is_physical, note)."""
    p = policy or load_policy()
    lp = p[lang]
    if series_id in lp["digital"]:
        return "digital_excluded", False, lp["digital"][series_id]
    if series_id in lp["physical"]:
        return "physical", True, ""
    # Unknown series: quarantine until a human classifies it (keeps new digital products out by default).
    return "needs_review", False, "new upstream series; classify in data/curation/series_policy.json"
