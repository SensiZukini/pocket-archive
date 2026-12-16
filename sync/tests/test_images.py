"""Offline tests for image URL normalisation, byte validation and repair resolution (no network)."""
import io, os, sqlite3, sys, tempfile, unittest
sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
from PIL import Image, ImageDraw
from pa_sync.image_urls import card_image_url, asset_url, is_complete, strip_to_base, tcgdex_cdn_candidates
from pa_sync import image_repair as ir

def png(w=245, h=337, blank=False, alpha=255, seed=0):
    im = Image.new("RGBA", (w, h), (200, 30, 30, alpha))
    if not blank:
        d = ImageDraw.Draw(im)
        for i in range(0, w, 12):
            d.rectangle([i, (i * 7 + seed) % h, i + 6, h], fill=((i * 3 + seed) % 255, 90, 160, alpha))
    b = io.BytesIO(); im.save(b, "PNG"); return b.getvalue()

class FakeNet:
    def __init__(self, routes): self.routes, self.count, self.seen = routes, 0, []
    def get(self, url, accept="image/*", method="GET"):
        self.count += 1; self.seen.append((method, url))
        r = self.routes.get(url)
        if r is None: return 404, {"content-type": "text/html"}, b"<html>not found</html>"
        if r == "timeout": return None, {}, b""
        if r == "503": return 503, {}, b""
        ct, body = r
        return 200, {"content-type": ct}, (b"" if method == "HEAD" else body)

CARD = {"key": "en/mep-001", "lang": "en", "set_id": "mep", "serie": "me", "local_id": "001", "name": "Pikachu", "api_image": None}
CDN = "https://assets.tcgdex.net/en/me/mep/001"

class UrlTests(unittest.TestCase):
    def test_base_gets_quality_and_ext(self):
        self.assertEqual(card_image_url("https://assets.tcgdex.net/en/base/base1/4", "high"), "https://assets.tcgdex.net/en/base/base1/4/high.png")
        self.assertEqual(card_image_url("https://assets.tcgdex.net/en/base/base1/4/", "low", "webp"), "https://assets.tcgdex.net/en/base/base1/4/low.webp")
    def test_complete_url_preserved_never_double_suffixed(self):
        for u in ["https://assets.tcgdex.net/en/base/base1/4/high.webp", "https://images.pokemontcg.io/svp/85_hires.png", "https://x.test/a.jpg?v=2"]:
            self.assertTrue(is_complete(u)); self.assertEqual(card_image_url(u, "low"), u)
    def test_logo_format_differs(self):
        self.assertEqual(asset_url("https://assets.tcgdex.net/en/base/base1/logo"), "https://assets.tcgdex.net/en/base/base1/logo.png")
        self.assertEqual(asset_url("https://assets.tcgdex.net/univ/base/base1/symbol.webp"), "https://assets.tcgdex.net/univ/base/base1/symbol.webp")
    def test_strip_and_candidates(self):
        self.assertEqual(strip_to_base(CDN + "/high.png"), CDN)
        self.assertEqual(tcgdex_cdn_candidates("ja", "SM", "SM9a", "010")[:2], ["https://assets.tcgdex.net/ja/SM/SM9a/010", "https://assets.tcgdex.net/ja/SM/SM9a/10"])
        self.assertIn("https://assets.tcgdex.net/en/ex/ex5.5/001", tcgdex_cdn_candidates("en", "ex", "ex5.5", "1"))
        self.assertEqual(tcgdex_cdn_candidates("en", "sv", "svp", "SVP-1"), ["https://assets.tcgdex.net/en/sv/svp/SVP-1"])
    def test_empty(self):
        self.assertIsNone(card_image_url(None)); self.assertIsNone(card_image_url("")); self.assertIsNone(asset_url(None))

class ValidationTests(unittest.TestCase):
    def check(self, ct, body):
        return ir.check_url(FakeNet({"u": (ct, body)}), "u")
    def test_ok(self):
        r = self.check("image/png", png()); self.assertEqual(r["result"], "ok"); self.assertEqual((r["w"], r["h"]), (245, 337)); self.assertTrue(r["dhash"])
    def test_html_disguised_as_image(self):
        self.assertEqual(self.check("image/png", b"<!doctype html><html>Image unavailable</html>")["result"], "not_image")
        self.assertEqual(self.check("text/html", png())["result"], "not_image")
    def test_blank_transparent_small_wrong_shape_corrupt(self):
        self.assertEqual(self.check("image/png", png(blank=True))["result"], "bad_image")
        self.assertEqual(self.check("image/png", png(alpha=0))["result"], "bad_image")
        self.assertEqual(self.check("image/png", png(100, 140))["result"], "bad_image")
        self.assertEqual(self.check("image/png", png(400, 400))["result"], "bad_image")   # square "unavailable" graphic
        self.assertEqual(self.check("image/png", png()[:300])["result"], "bad_image")     # truncated
    def test_http_and_transient(self):
        self.assertEqual(ir.check_url(FakeNet({}), "missing")["result"], "http_error")
        self.assertEqual(ir.check_url(FakeNet({"t": "timeout"}), "t")["result"], "timeout")
        self.assertEqual(ir.check_url(FakeNet({"s": "503"}), "s")["result"], "server_error")

class ResolveTests(unittest.TestCase):
    def test_listed_image_ok(self):
        c = dict(CARD, api_image=CDN)
        net = FakeNet({CDN + "/low.png": ("image/png", png()), CDN + "/high.png": ("image/png", png())})
        r = ir.resolve(net, c, None, {}, None, None)
        self.assertEqual((r["state"], r["source"], r["ext"], r["high"], r["category"]), ("ok", "tcgdex", "png", 1, None))
    def test_api_omits_image_cdn_has_it(self):
        net = FakeNet({CDN + "/low.png": ("image/png", png()), CDN + "/high.png": ("image/png", png())})
        r = ir.resolve(net, CARD, None, {}, None, None)
        self.assertEqual((r["state"], r["source"], r["category"], r["match"]), ("ok", "tcgdex-cdn", "A", "exact_printing"))
    def test_format_only_in_webp_and_no_high(self):
        net = FakeNet({CDN + "/low.webp": ("image/png", png())})
        r = ir.resolve(net, dict(CARD, api_image=CDN), None, {}, None, None)
        self.assertEqual((r["state"], r["ext"], r["high"], r["category"]), ("ok", "webp", 0, "A"))
    def test_nothing_anywhere_is_unresolved_not_substituted(self):
        r = ir.resolve(FakeNet({}), CARD, None, {}, None, None)
        self.assertEqual((r["state"], r["issue"], r["category"]), ("unresolved", "no_source", "C"))
        rj = ir.resolve(FakeNet({}), dict(CARD, key="ja/SV11B-001", lang="ja"), None, {}, None, None)
        self.assertEqual(rj["issue"], "ja_no_license")
    def test_listed_but_missing(self):
        r = ir.resolve(FakeNet({}), dict(CARD, api_image=CDN), None, {}, None, None)
        self.assertEqual((r["state"], r["issue"]), ("unresolved", "listed_missing"))
    def test_outage_keeps_last_good(self):
        prev = {"state": "ok", "source": "tcgdex", "url": CDN, "ext": "png", "high": 1, "fails": 0, "match": "exact_printing"}
        net = FakeNet({CDN + "/low.png": "timeout", "https://assets.tcgdex.net/en/me/mep/001/low.png": "timeout"})
        r = ir.resolve(net, dict(CARD, api_image=CDN), prev, {}, None, None)
        self.assertEqual((r["state"], r["url"], r["issue"]), ("ok", CDN, "recheck_transient"))
    def test_definitive_failure_demotes_only_second_time(self):
        prev = {"state": "ok", "source": "tcgdex", "url": CDN, "ext": "png", "high": 1, "fails": 0}
        r1 = ir.resolve(FakeNet({}), dict(CARD, api_image=CDN), prev, {}, None, None)
        self.assertEqual((r1["state"], r1["fails"]), ("ok", 1))
        r2 = ir.resolve(FakeNet({}), dict(CARD, api_image=CDN), dict(prev, fails=1), {}, None, None)
        self.assertEqual(r2["state"], "unresolved")
    def test_manual_corrections_win(self):
        net = FakeNet({CDN + "/low.png": ("image/png", png()), CDN + "/high.png": ("image/png", png())})
        r = ir.resolve(net, dict(CARD, api_image=CDN), None, {"en/mep-001": {"unresolved": "TCGdex file shows the wrong card"}}, None, None)
        self.assertEqual((r["state"], r["issue"], r["source"]), ("unresolved", "manual", "manual"))
        fixed = "https://example.test/mep-001.png"
        net2 = FakeNet({fixed: ("image/png", png())})
        r2 = ir.resolve(net2, CARD, None, {"en/mep-001": {"url": fixed, "note": "checked by hand"}}, None, None)
        self.assertEqual((r2["state"], r2["source"], r2["url"]), ("ok", "manual", fixed))
    def test_english_fallback_needs_identity_match(self):
        class FB:
            def resolve(self, s, local, name):
                return ("https://images.pokemontcg.io/x/1_hires.png", "pokemontcg-data:x number+name") if (local, name) == ("001", "Pikachu") else (None, "no match")
        net = FakeNet({"https://images.pokemontcg.io/x/1_hires.png": ("image/png", png())})
        r = ir.resolve(net, CARD, None, {}, FB(), {"id": "mep"})
        self.assertEqual((r["state"], r["source"]), ("ok", "pokemontcg"))
        r2 = ir.resolve(net, dict(CARD, name="Raichu"), None, {}, FB(), {"id": "mep"})
        self.assertEqual(r2["state"], "unresolved")
        # Japanese cards never take an English image.
        r3 = ir.resolve(net, dict(CARD, key="ja/x-001", lang="ja"), None, {}, FB(), {"id": "mep"})
        self.assertEqual(r3["state"], "unresolved")

class FallbackHostTests(unittest.TestCase):
    def test_unreviewed_fallback_host_is_reported_not_used(self):
        class FB:
            def resolve(self, s, local, name): return "https://images.scrydex.com/pokemon/x-1/large", "pokemontcg-data:x number+name"
        net = FakeNet({"https://images.scrydex.com/pokemon/x-1/large": ("image/png", png())})
        r = ir.resolve(net, CARD, None, {}, FB(), {"id": "mep"})
        self.assertEqual((r["state"], r["issue"]), ("unresolved", "fallback_host_not_permitted"))
        self.assertFalse(any("scrydex" in u for _, u in net.seen), "must not even request the unreviewed host")

class DuplicateTests(unittest.TestCase):
    def test_identical_bytes_on_different_cards_are_suspect(self):
        db = ir.open_state(os.path.join(tempfile.mkdtemp(), "s.sqlite"))
        for k, n, sha in [("en/a-1", "Pikachu", "X"), ("en/b-2", "Raichu", "X"), ("en/c-3", "Mew", "Y")]:
            db.execute("insert into cards(key,lang,set_id,name) values (?,?,?,?)", (k, "en", k[3], n))
            db.execute("insert into manifest(key,state,source,sha) values (?,?,?,?)", (k, "ok", "tcgdex", sha))
        self.assertEqual(ir.mark_duplicates(db), 2)
        states = dict(db.execute("select key,state from manifest"))
        self.assertEqual(states, {"en/a-1": "suspect", "en/b-2": "suspect", "en/c-3": "ok"})

class CommittedManifestTests(unittest.TestCase):
    """Data gate on the committed manifest: every record is complete and the app copy agrees with it."""
    ROOT = os.path.join(os.path.dirname(__file__), "..", "..")
    def rows(self, lang):
        import json
        p = os.path.join(self.ROOT, "data", "images", f"manifest_{lang}.jsonl")
        if not os.path.exists(p): self.skipTest("no manifest yet")
        return [json.loads(l) for l in open(p, encoding="utf-8")]
    def test_records_are_complete_and_consistent(self):
        import json
        self.rows("en")
        app = json.load(open(os.path.join(self.ROOT, "PocketArchive", "Resources", "image_manifest.json")))
        for lang in ("en", "ja"):
            rows = self.rows(lang)
            self.assertEqual(len({r["key"] for r in rows}), len(rows), "one record per printing")
            for r in rows:
                self.assertTrue(r["key"].startswith(lang + "/"))
                self.assertIn(r["state"], ("ok", "unresolved", "suspect", "review"))
                self.assertTrue(r.get("checked"), r["key"])
                if r["state"] == "ok":
                    for f in ("source", "url", "w", "h", "mime", "sha", "match"):
                        self.assertTrue(r.get(f), f"{r['key']} missing {f}")
                    self.assertTrue(r["mime"].startswith("image/"))
                    if lang == "ja": self.assertNotEqual(r["source"], "pokemontcg", "no English image for a Japanese card")
                    if r["source"] == "tcgdex-cdn": self.assertEqual(app["repair"].get(r["key"]), r["url"])
                    if r["source"] == "pokemontcg": self.assertEqual(app["full"].get(r["key"]), r["url"])
                    if r["source"] == "cardcorpus":
                        ev = r.get("evidence") or {}
                        self.assertEqual(ev.get("verdict"), "exact", f"{r['key']}: only identity-corroborated candidates are shown")
                        self.assertTrue(ev.get("rule"), r["key"])
                        self.assertEqual(app["cc"].get(r["key"]), ev.get("picture"))
                        self.assertIn(ev["picture"], r["url"])
                else:
                    self.assertTrue(r.get("issue"), r["key"])
                    self.assertIn(r["key"], app["unresolved"])
                    self.assertIn(app["unresolved"][r["key"]], app["reasons"])
                    self.assertNotIn(r["key"], app.get("cc", {}), "a candidate that is not accepted is never shown")

if __name__ == "__main__":
    unittest.main()
