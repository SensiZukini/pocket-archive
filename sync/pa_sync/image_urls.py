"""Central image-URL normalisation. Every card-image URL in the sync jobs is built here; the app mirrors
these rules in Catalog.swift (`CardImageURL`). Kept dependency-free so tests can import it alone.

TCGdex card images: the API's `image` field is a *base* (no quality, no extension):
    https://assets.tcgdex.net/en/base/base1/4  ->  .../4/high.png  or  .../4/low.webp
TCGdex logos and symbols use a different form: base + ".png" (no quality segment).
Not every format exists for every card (e.g. en/ex7-88 has low.png but no low.webp), so the format is
recorded per card by the repair job instead of being assumed.
"""
from __future__ import annotations
import re

QUALITIES = ("low", "high")
EXTS = ("png", "webp", "jpg")
_COMPLETE = re.compile(r"/(low|high)\.(png|webp|jpg)$", re.I)
_HAS_EXT = re.compile(r"\.(png|webp|jpe?g|gif|avif)$", re.I)

def is_complete(url: str) -> bool:
    """True when the URL already names a file (quality+ext, or any image extension)."""
    path = url.split("?", 1)[0].split("#", 1)[0]
    return bool(_COMPLETE.search(path) or _HAS_EXT.search(path))

def card_image_url(base: str | None, quality: str = "high", ext: str = "png") -> str | None:
    """`{base}/{quality}.{ext}`; complete URLs are returned unchanged (never double-suffixed)."""
    if not base:
        return None
    base = base.strip()
    if is_complete(base):
        return base
    if quality not in QUALITIES or ext not in EXTS:
        raise ValueError(f"bad quality/ext {quality}/{ext}")
    return f"{base.rstrip('/')}/{quality}.{ext}"

def asset_url(base: str | None, ext: str = "png") -> str | None:
    """Logos and symbols: `{base}.{ext}` (no quality segment); complete URLs unchanged."""
    if not base:
        return None
    base = base.strip()
    return base if is_complete(base) else f"{base}.{ext}"

def strip_to_base(url: str) -> str:
    """Inverse of card_image_url for TCGdex card URLs: drop a trailing /{quality}.{ext}."""
    return _COMPLETE.sub("", url)

def tcgdex_cdn_candidates(lang: str, serie: str, set_id: str, local_id: str) -> list[str]:
    """Bases to probe when the API record has no `image`. TCGdex stores assets at
    assets.tcgdex.net/{lang}/{serie}/{set}/{localId}; the serie segment is sometimes lowercase."""
    out = []
    # Same card number written differently ("1" vs "001", e.g. en/ex5.5): identity is unchanged.
    ids = [local_id]
    if local_id.isdigit():
        ids += [local_id.zfill(3), local_id.lstrip("0") or "0"]
    for s in (serie, serie.lower()):
        for l in ids:
            b = f"https://assets.tcgdex.net/{lang}/{s}/{set_id}/{l}"
            if b not in out:
                out.append(b)
    return out
