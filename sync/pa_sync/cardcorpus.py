"""CardCorpus adapter: a candidate source for cards TCGdex and pokemon-tcg-data have no image for.

CardCorpus (https://www.cardcorpus.com, data CC BY 4.0) publishes a TCGdex id crosswalk (`v1/ids/tcgdex.json`), set
files with each card's printed number, printed name, species and variants, and one picture per variant served from
img.cardcorpus.com ("Fetch single pictures from img.cardcorpus.com"; the whole archive is on Hugging Face). Card
pictures are (c) The Pokemon Company et al.; the licence covers CardCorpus's compiled data, not the artwork, which is
the same footing as TCGdex. Attribution: "Card data and pictures from CardCorpus (cardcorpus.com)".

A crosswalk entry is a lead, not proof. `assess()` checks it against the app's own catalog record and TCGdex's card
details, and returns one of:
  exact   - same language; same set (via the crosswalk); the photo is of this card's standard/print-run variant; and
            the identity is corroborated (see RULES below);
  review  - plausible but not corroborated (e.g. a repeated name in an unnumbered set): held for a person to review;
  reject  - contradicted (language, card type, species, or the photo is of a different card or a stamp/jumbo variant).
Never matched by synthetic ordinal alone.
"""
from __future__ import annotations
import json, os, re, unicodedata, urllib.parse
from collections import Counter

LIVE = "https://pokemon.cardcorpus.com/v1"
PICTURE = "https://img.cardcorpus.com/s1/{width}/{id}.avif"
HOST = "img.cardcorpus.com"
DETAIL_WIDTH = 960   # validated and used for the detail view; the app's thumbnails use the 480 px rendition of the same id
ATTRIBUTION = "Card data and pictures from CardCorpus (cardcorpus.com), CC BY 4.0; card images (c) The Pokemon Company"

RULES = """\
Identity is corroborated when, besides language and crosswalk set:
  N+M  printed number equals the catalog number and the name matches (printed or English name);
  N+D  printed number matches, the name differs (TCGdex machine-translated many old Japanese names), and TCGdex's
       details agree on card type and, for a Pokemon, its National Pokedex number(s);
  U+M  the set prints no collector numbers and the name matches a name that is unique in the set;
  U+D  the set prints no collector numbers, the name differs, and the Pokedex number is unique in the set and agrees;
  S+M  the catalog numbers the whole set differently from the printed numbers (a reprint collection printing original
       numbers), and the name matches a name that is unique in the set.
Any disagreement with TCGdex's details (card type, Pokedex number) sends the card to review, never to exact.
Anything else with no contradiction is `review`."""

def picture_url(pid: str, width: int = DETAIL_WIDTH) -> str:
    return PICTURE.format(width=width, id=pid)

def norm(s) -> str:
    s = unicodedata.normalize("NFKC", s or "").lower()
    s = s.replace("basic ", "").replace("基本", "")
    return re.sub(r"[\s・･\-'’.:δ☆★【】\[\]()（）]|デルタ種", "", s)

def num_key(s) -> str:
    s = unicodedata.normalize("NFKC", urllib.parse.unquote(str(s or ""))).strip().lower()
    s = s.split("/")[0]
    return s.lstrip("0") or s

CC_TYPES = {"pokemon": "Pokemon", "trainer": "Trainer", "energy": "Energy"}

class CardCorpus:
    """Reads a local checkout (`root` = path to the dataset's v1 directory) or the live files via `fetch`."""
    def __init__(self, root: str | None = None, fetch=None):
        self.root, self.fetch = root, fetch
        self._sets: dict[str, dict] = {}
        self.crosswalk = self._load("ids/tcgdex.json")["cards"]

    def _load(self, rel: str):
        if self.root:
            with open(os.path.join(self.root, rel), encoding="utf-8") as f:
                return json.load(f)
        return self.fetch(f"{LIVE}/{rel}")

    def set_file(self, set_id: str) -> dict:
        if set_id not in self._sets:
            d = self._load(f"sets/{set_id}.json")
            d["_by_id"] = {c["id"]: c for c in d.get("cards", [])}
            self._sets[set_id] = d
        return self._sets[set_id]

    def lookup(self, lang: str, tcgdex_id: str):
        p = self.crosswalk.get(lang, {}).get(tcgdex_id)
        if not p: return None, None
        s = self.set_file(p["set"])
        return s, s["_by_id"].get(p["id"])

def _species(c) -> set[int]:
    return {s["id"] for s in c.get("species") or [] if isinstance(s.get("id"), int)}

def assess(cc: CardCorpus, card: dict, detail: dict | None, siblings: list[dict] | None = None) -> dict:
    """card: {key, lang, set_id, local_id, name}. detail: TCGdex card detail subset {dexId, category} (may be None).
    siblings: the catalog's other cards in the same set ({key, name, dexId}) for uniqueness checks."""
    lang, tid = card["key"].split("/", 1)
    s, c = cc.lookup(lang, tid)
    out = {"verdict": "reject", "evidence": [], "conflicts": []}
    if c is None:
        out["conflicts"].append("no CardCorpus record for this TCGdex id"); out["verdict"] = "none"; return out
    pic = (c.get("picture") or {}).get("front") or {}
    of = pic.get("of") or {}
    variant = next((v for v in c.get("variants") or [] if v.get("id") == of.get("id")), {})
    printed = (c.get("number") or {}).get("printed")
    out.update(cc_set=s["id"], cc_card=c["id"], cc_set_name=s.get("name"), cc_name=c.get("name"),
               cc_english=c.get("englishName"), cc_printed=printed, picture=pic.get("image"),
               photo_variant=of.get("id"), photo_role=variant.get("role"), photo_edition=variant.get("edition"),
               photo_finish=variant.get("finish"), cc_type=c.get("cardType"), cc_species=sorted(_species(c)),
               has_first_edition_run=any(v.get("edition") == "first_edition" for v in c.get("variants") or []),
               cc_page=f"{LIVE}/sets/{s['id']}.json#{urllib.parse.quote(c['id'])}")
    if not pic.get("image"):
        out["conflicts"].append("CardCorpus has no picture for this card"); out["verdict"] = "none"; return out
    # Hard contradictions.
    if c.get("language") != lang:
        out["conflicts"].append(f"language {c.get('language')} is not {lang}")
    if of and (of.get("set") != s["id"] or of.get("card") != c["id"]):
        out["conflicts"].append(f"the picture is of another card ({of.get('set')}/{of.get('card')})")
    if variant.get("role") not in ("standard", "print_run"):
        out["conflicts"].append(f"the picture is of the {of.get('id')} variant ({variant.get('role')}), not this printing")
    if out["conflicts"]:
        return out
    # Contradictions with TCGdex's details: TCGdex itself can be wrong, so these go to a person, never auto-accept.
    soft = []
    if detail and detail.get("category") and c.get("cardType") and CC_TYPES.get(c["cardType"]) != detail["category"]:
        soft.append(f"card type {c['cardType']} vs TCGdex {detail['category']}")
    dex = set(detail.get("dexId") or []) if detail else set()
    sp = _species(c)
    if dex and sp and not (dex & sp):
        soft.append(f"Pokedex {sorted(sp)} vs TCGdex {sorted(dex)}")

    numbered = bool(printed) and not str(printed).lower().startswith("no.")
    num_ok = numbered and num_key(card["local_id"]) == num_key((c.get("number") or {}).get("short") or printed)
    name_ok = norm(card["name"]) in {norm(c.get("name")), norm(c.get("englishName"))}
    dex_ok = bool(dex and sp and dex == sp)
    type_ok = bool(detail and detail.get("category") and CC_TYPES.get(c.get("cardType")) == detail["category"])
    sib = siblings or []
    same_name = sum(1 for x in sib if norm(x.get("name")) == norm(card["name"]))
    same_dex = sum(1 for x in sib if dex and set(x.get("dexId") or []) == dex)
    if num_ok: out["evidence"].append(f"printed number {printed}")
    if name_ok: out["evidence"].append("name")
    if dex_ok: out["evidence"].append(f"Pokedex {sorted(dex)}")
    if type_ok: out["evidence"].append(f"type {detail['category']}")
    out["evidence"].append(f"photo of the {of.get('id')} variant")

    synthetic = numbered and not num_ok and _numbering_differs(cc, card, sib)
    if soft: rule = None
    elif num_ok and name_ok: rule = "N+M"
    elif num_ok and type_ok and (dex_ok or c.get("cardType") != "pokemon"): rule = "N+D"
    elif not numbered and name_ok and same_name <= 1: rule = "U+M"
    elif not numbered and dex_ok and same_dex <= 1 and type_ok: rule = "U+D"
    elif synthetic and name_ok and same_name <= 1: rule = "S+M"
    else: rule = None
    if rule:
        out["verdict"], out["rule"] = "exact", rule
        if not name_ok:
            out["name_correction"] = {"catalog": card["name"], "printed": c.get("name"), "english": c.get("englishName"),
                                      "basis": f"CardCorpus printed name; {rule}: " + ", ".join(out["evidence"][:-1])}
    else:
        out["verdict"] = "review"
        why = list(soft)
        if numbered and not num_ok and not (synthetic and name_ok): why.append(f"printed number {printed} vs catalog {card['local_id']}")
        if not name_ok: why.append(f"name {c.get('name')!r} vs catalog {card['name']!r}")
        if not numbered and same_name > 1: why.append(f"{same_name} cards share this name in the set")
        if not numbered and dex and same_dex > 1: why.append(f"{same_dex} cards share this Pokedex number in the set")
        if not detail: why.append("no TCGdex details to corroborate")
        out["review_reason"] = "; ".join(why) or "not corroborated"
    return out

def _numbering_differs(cc: CardCorpus, card: dict, sib: list[dict]) -> bool:
    """True when the catalog numbers this whole set differently from the printed numbers (e.g. a reprint collection
    printing each card's original number): most of the set's crosswalked cards disagree on number."""
    lang = card["key"].split("/", 1)[0]
    ck = (lang, card.get("set_id"))
    cache = cc.__dict__.setdefault("_numbering", {})
    if ck in cache: return cache[ck]
    agree = differ = 0
    for x in sib:
        _, c = cc.lookup(lang, x["key"].split("/", 1)[1])
        if not c or not (c.get("number") or {}).get("printed"): continue
        if num_key(x.get("local_id")) == num_key((c.get("number") or {}).get("short") or c["number"]["printed"]): agree += 1
        else: differ += 1
    cache[ck] = differ >= 3 and differ > 4 * agree
    return cache[ck]

def depicts_for(a: dict) -> str | None:
    """What the picture shows that the app should say: a 1st Edition run is labelled as such."""
    if a.get("photo_edition") == "first_edition": return "1st-edition"
    if a.get("has_first_edition_run"): return "no-1st-edition-stamp"
    return None

def summarize(results: list[dict]) -> dict:
    return {"verdicts": dict(Counter(r["verdict"] for r in results)),
            "rules": dict(Counter(r.get("rule") for r in results if r.get("rule")))}
