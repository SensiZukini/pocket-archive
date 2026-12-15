"""Variant (edition × finish × distribution) normalisation shared by catalog-sync, price-sync and the app.

Only combinations the source supplies become rows. Nothing is generated as a cartesian product.
"""
from __future__ import annotations

def variant_key(v: dict) -> str:
    stamps = ",".join(sorted(v.get("stamp") or [])) or "-"
    return f"{v.get('type') or 'unknown'}|{v.get('subtype') or '-'}|{stamps}|{v.get('foil') or '-'}|{v.get('size') or 'standard'}"

def edition_of(v: dict) -> str | None:
    stamps = v.get("stamp") or []
    if "1st-edition" in stamps: return "1st-edition"
    sub = v.get("subtype")
    if sub in ("unlimited", "shadowless"): return sub
    if sub == "1999-2000-copyright": return "unlimited"
    return None

LEGACY_MAP = {  # legacy flag -> (finish, edition, stamps)
    "normal": ("normal", None, []), "holo": ("holo", None, []), "reverse": ("reverse", None, []),
    "firstEdition": ("unknown", "1st-edition", ["1st-edition"]), "wPromo": ("unknown", None, ["w-promo"]),
}

def variants_from_card(card: dict) -> list[dict]:
    """Rows for card_variants from a TCGdex card detail."""
    rows, seen = [], set()
    for v in card.get("variants_detailed") or []:
        k = variant_key(v)
        if k in seen: continue
        seen.add(k)
        tp = v.get("thirdParty") or {}
        rows.append({"variant_key": k, "finish": v.get("type") or "unknown", "edition": edition_of(v),
                     "subtype": v.get("subtype"), "stamps": sorted(v.get("stamp") or []), "foil": v.get("foil"),
                     "size": v.get("size"), "source": "variants_detailed",
                     "tcgplayer_product_id": tp.get("tcgplayer"), "cardmarket_product_id": tp.get("cardmarket"),
                     "pricing": v.get("pricing") or {}})
    if rows:
        return rows
    for flag, on in (card.get("variants") or {}).items():
        if on and flag in LEGACY_MAP:
            fin, ed, st = LEGACY_MAP[flag]
            rows.append({"variant_key": flag, "finish": fin, "edition": ed, "subtype": None, "stamps": st, "foil": None,
                         "size": None, "source": "legacy_flags", "tcgplayer_product_id": None,
                         "cardmarket_product_id": None, "pricing": {}})
    return rows

TCGPLAYER_QUOTES = {"marketPrice": "market", "lowPrice": "low", "midPrice": "mid", "highPrice": "high", "directLowPrice": "direct-low"}
CARDMARKET_QUOTES = ["avg", "low", "trend", "avg1", "avg7", "avg30", "avg-holo", "low-holo", "trend-holo", "avg1-holo", "avg7-holo", "avg30-holo"]

def _minor(val):
    """Provider number -> minor units; malformed values become None (skipped, never guessed)."""
    try:
        f = float(val)
    except (TypeError, ValueError):
        return None
    return round(f * 100) if f == f and f not in (float("inf"), float("-inf")) else None

def price_points(variant_pricing: dict) -> list[dict]:
    """Flatten one variant's TCGdex pricing into observation dicts (aggregate quotes, never sales)."""
    out = []
    tp = variant_pricing.get("tcgplayer") or {}
    for sub, block in tp.items():
        if not isinstance(block, dict): continue
        for field, q in TCGPLAYER_QUOTES.items():
            if field in block:
                val = block[field]
                out.append({"provider": "tcgplayer", "quote_type": f"{q}:{sub}", "currency": tp.get("unit") or "USD",
                            "amount_minor": _minor(val),
                            "source_product_id": str(block.get("productId") or ""), "source_updated_at": tp.get("updated")})
    cm = variant_pricing.get("cardmarket") or {}
    for q in CARDMARKET_QUOTES:
        if q in cm:
            val = cm[q]
            out.append({"provider": "cardmarket", "quote_type": q, "currency": cm.get("unit") or "EUR",
                        "amount_minor": _minor(val),
                        "source_product_id": str(cm.get("idProduct") or ""), "source_updated_at": cm.get("updated")})
    return [p for p in out if p["source_updated_at"]]
