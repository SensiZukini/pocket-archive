import os, sys, unittest
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from pa_sync.policy import classify_series
from pa_sync.variants import variants_from_card, variant_key, price_points
from pa_sync.images import norm_number, norm_name, sniff
from pa_sync.common import scrub

class Policy(unittest.TestCase):
    def test_pocket_excluded_by_series_id(self):
        self.assertEqual(classify_series("en", "tcgp")[:2], ("digital_excluded", False))
    def test_japanese_pmcg_is_physical(self):  # ポケットモンスターカードゲーム must not be keyword-filtered
        self.assertEqual(classify_series("ja", "PMCG")[:2], ("physical", True))
    def test_unknown_series_quarantined(self):
        self.assertEqual(classify_series("en", "brand-new")[:2], ("needs_review", False))

class Variants(unittest.TestCase):
    card = {"variants_detailed": [
        {"type": "holo", "subtype": "unlimited", "size": "standard", "thirdParty": {"tcgplayer": 1}},
        {"type": "holo", "subtype": "shadowless", "size": "standard", "stamp": ["1st-edition"]},
        {"type": "holo", "subtype": "unlimited", "size": "standard"}],  # duplicate key collapses
        "variants": {"normal": True, "holo": True, "reverse": True, "firstEdition": True}}
    def test_only_supplied_combinations(self):
        rows = variants_from_card(self.card)
        self.assertEqual(len(rows), 2)  # no cartesian product from the legacy flags
        self.assertEqual(rows[1]["edition"], "1st-edition")
    def test_legacy_fallback(self):
        rows = variants_from_card({"variants": {"normal": True, "reverse": True, "holo": False}})
        self.assertEqual([r["variant_key"] for r in rows], ["normal", "reverse"])
    def test_key_stable(self):
        self.assertEqual(variant_key({"type": "reverse"}), "reverse|-|-|-|standard")
    def test_price_points_skip_undated(self):
        self.assertEqual(price_points({"tcgplayer": {"normal": {"marketPrice": 1.0}}}), [])
        pts = price_points({"tcgplayer": {"updated": "2026-01-01T00:00:00Z", "unit": "USD", "normal": {"marketPrice": 1.25, "lowPrice": None}}})
        self.assertEqual({(p["quote_type"], p["amount_minor"]) for p in pts}, {("market:normal", 125), ("low:normal", None)})

class Images(unittest.TestCase):
    def test_numbers(self):
        self.assertEqual(norm_number("085"), "85"); self.assertEqual(norm_number("TG07"), "tg7"); self.assertEqual(norm_number("SV025"), "sv25")
    def test_names(self):
        self.assertEqual(norm_name("Flabébé"), "flabebe"); self.assertEqual(norm_name("Pikachu & Zekrom-GX"), "pikachuandzekromgx")
    def test_sniff_rejects_html(self):
        self.assertIsNone(sniff(b"<html>not found</html>")); self.assertEqual(sniff(b"\x89PNG\r\n\x1a\nxxxx"), "png")

class Logging(unittest.TestCase):
    def test_scrub(self):
        self.assertNotIn("hunter2", scrub("postgresql://pa_ingest:hunter2@db.example.co:5432/postgres"))
        self.assertNotIn("abc", scrub("https://x.test/?apikey=abc&q=1"))

if __name__ == "__main__":
    unittest.main()
