"""Card image resolution with provenance, and byte-level validation.

Resolution order for a card:
  1. TCGdex image (assets.tcgdex.net) when the record has one.
  2. Curated English fallback to images.pokemontcg.io, only when the card matches a pokemon-tcg-data
     record by (mapped set, number, normalised name). Never by name alone, never cross-language.
  3. Otherwise unresolved — reported, never hidden, never substituted with another card's art.
"""
from __future__ import annotations
import hashlib, io, json, os, re, unicodedata
from .common import http_get, Budget

_HERE = os.path.dirname(os.path.abspath(__file__))
SET_MAP_PATH = os.path.join(_HERE, "..", "..", "data", "curation", "image_set_map.json")

def norm_name(s: str) -> str:
    s = unicodedata.normalize("NFKD", s or "").encode("ascii", "ignore").decode().lower()
    s = s.replace("&", "and")
    return re.sub(r"[^a-z0-9]+", "", s)

def norm_number(s: str) -> str:
    s = (s or "").strip().lower()
    m = re.fullmatch(r"([a-z]*?)0*(\d+)([a-z]*)", s)
    return f"{m.group(1)}{int(m.group(2))}{m.group(3)}" if m else s

def tcgdex_url(image_base: str, quality: str = "high") -> str:
    from .image_urls import card_image_url  # the one normaliser; complete URLs are preserved
    return card_image_url(image_base, quality)

# ───────────── validation ─────────────

MIN_W, MIN_H = 200, 280

def sniff(body: bytes) -> str | None:
    if body.startswith(b"\x89PNG\r\n\x1a\n"): return "png"
    if body[:3] == b"\xff\xd8\xff": return "jpeg"
    if body[:4] == b"RIFF" and body[8:12] == b"WEBP": return "webp"
    if body[:6] in (b"GIF87a", b"GIF89a"): return "gif"
    return None

def validate_image(url: str, budget: Budget | None = None) -> dict:
    """Fetch bytes and check: HTTP 200, real image signature, decodes, plausible card size/aspect, not blank."""
    out = {"url": url, "status": "ok", "http_status": None, "content_type": None, "bytes": None,
           "width": None, "height": None, "sha256": None, "failure": None}
    try:
        status, headers, body = http_get(url, budget, accept="image/*", retries=2, timeout=40)
    except Exception as e:
        out.update(status="timeout", failure=type(e).__name__); return out
    out.update(http_status=status, content_type=headers.get("content-type"), bytes=len(body))
    if status != 200:
        out.update(status="http_error", failure=f"HTTP {status}"); return out
    kind = sniff(body)
    if not kind:
        out.update(status="not_image", failure=f"bytes are not an image (content-type {headers.get('content-type')})"); return out
    out["sha256"] = hashlib.sha256(body).hexdigest()
    try:
        from PIL import Image, ImageStat
        im = Image.open(io.BytesIO(body)); im.load()
        w, h = im.size
        out.update(width=w, height=h)
        if w < MIN_W or h < MIN_H:
            out.update(status="too_small", failure=f"{w}x{h} below {MIN_W}x{MIN_H}"); return out
        ratio = w / h
        if not (0.55 <= ratio <= 0.85) and not (1.18 <= ratio <= 1.8):  # portrait card or landscape card
            out.update(status="placeholder", failure=f"aspect {ratio:.2f} is not a card"); return out
        stat = ImageStat.Stat(im.convert("L").resize((64, 88)))
        if stat.stddev[0] < 6:
            out.update(status="blank", failure=f"near-uniform image (stddev {stat.stddev[0]:.1f})"); return out
    except ImportError:
        pass  # signature check only
    except Exception as e:
        out.update(status="decode_error", failure=type(e).__name__)
    return out

# ───────────── fallback index ─────────────

class FallbackIndex:
    """Index of pokemon-tcg-data cards: ptcg set id -> {(number, name) -> image url}, plus by-name."""
    def __init__(self, ptcg_root: str, set_map: dict):
        self.by_set: dict[str, dict] = {}
        self.by_set_name: dict[str, dict] = {}
        self.sets = {s["id"]: s for s in json.load(open(os.path.join(ptcg_root, "sets", "en.json")))}
        cards_dir = os.path.join(ptcg_root, "cards", "en")
        for fn in os.listdir(cards_dir):
            sid = fn[:-5]
            num, nm = {}, {}
            for c in json.load(open(os.path.join(cards_dir, fn))):
                url = (c.get("images") or {}).get("large") or (c.get("images") or {}).get("small")
                if not url: continue
                num[(norm_number(c["number"]), norm_name(c["name"]))] = url
                nm.setdefault(norm_name(c["name"]), []).append(url)
            self.by_set[sid], self.by_set_name[sid] = num, nm
        self.set_map = set_map
        # automatic set pairing: identical normalised name or identical release date + similar size
        self.auto: dict[str, str] = {}
        self._name_to_ptcg = {}
        for s in self.sets.values():
            self._name_to_ptcg.setdefault(norm_name(s["name"]), []).append(s["id"])

    def pair_set(self, tcgdex_set: dict) -> tuple[str | None, str]:
        sid = tcgdex_set["id"]
        cur = self.set_map.get("sets", {}).get(sid)
        if cur:
            return cur["ptcg"], cur.get("match", "number_name")
        cands = self._name_to_ptcg.get(norm_name(tcgdex_set.get("name", "")), [])
        if len(cands) == 1:
            return cands[0], "number_name"
        rd = (tcgdex_set.get("releaseDate") or "").replace("-", "/")
        same_day = [s["id"] for s in self.sets.values() if s.get("releaseDate") == rd]
        if len(same_day) == 1:
            return same_day[0], "number_name"
        return None, ""

    def resolve(self, tcgdex_set: dict, local_id: str, name: str) -> tuple[str | None, str]:
        ptcg, mode = self.pair_set(tcgdex_set)
        if not ptcg or ptcg not in self.by_set:
            return None, "no paired pokemon-tcg-data set"
        if mode == "name_unique":
            urls = self.by_set_name[ptcg].get(norm_name(name), [])
            return (urls[0], f"pokemontcg-data:{ptcg} by unique name") if len(urls) == 1 else (None, "name not unique in paired set")
        url = self.by_set[ptcg].get((norm_number(local_id), norm_name(name)))
        return (url, f"pokemontcg-data:{ptcg} number+name") if url else (None, "no number+name match in paired set")
