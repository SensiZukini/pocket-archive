"""Offline tests for the CardCorpus adapter: identity rules, rejection of substitutions, pipeline states, pacing."""
import json, os, sys, tempfile, unittest
sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
sys.path.insert(0, os.path.dirname(__file__))
from pa_sync import cardcorpus as cc
from pa_sync import image_repair as ir
from test_images import FakeNet, png

PIC = "fe954845648ed459fd6d4a11311e6bc2"

def card(cid, name, printed, species=None, ctype="pokemon", lang="ja", variant="first-edition-non-holo", role="standard",
         of_card=None, pic=PIC, english=None):
    c = {"$kind": "card", "set": "japanese/adv", "id": cid, "name": name, "englishName": english or name,
         "number": {"printed": printed, "short": printed.split("/")[0]} if printed else {}, "cardType": ctype,
         "language": lang, "species": [{"$kind": "species", "id": s} for s in (species or [])],
         "variants": [{"id": variant, "role": role, "edition": "first_edition" if "first" in variant else "unlimited"}]}
    if pic:
        c["picture"] = {"front": {"image": pic, "of": {"$kind": "variant", "set": "japanese/adv", "card": of_card or cid, "id": variant}}}
    return c

class Corpus(cc.CardCorpus):
    def __init__(self, cards, crosswalk):
        self.root, self.fetch = None, None
        self._sets = {"japanese/adv": {"id": "japanese/adv", "name": "ADV", "cards": cards, "_by_id": {c["id"]: c for c in cards}}}
        self.crosswalk = crosswalk

def mk(cards, xw):
    return Corpus(cards, {"ja": {k: {"$kind": "card", "set": "japanese/adv", "id": v} for k, v in xw.items()}})

KOFFING = {"key": "ja/ADV1-001", "lang": "ja", "set_id": "ADV1", "local_id": "001", "name": "ドガース"}

class AssessTests(unittest.TestCase):
    def test_number_and_name_is_exact(self):
        c = mk([card("001", "ドガース", "001/055", [109])], {"ADV1-001": "001"})
        a = cc.assess(c, KOFFING, {"dexId": [109], "category": "Pokemon"})
        self.assertEqual((a["verdict"], a["rule"]), ("exact", "N+M"))
        self.assertEqual(cc.depicts_for(a), "1st-edition")

    def test_mistranslated_name_needs_number_type_and_pokedex(self):
        c = mk([card("005", "ナゾノクサ", "005/128", [43], english="Oddish")], {"E1-005": "005"})
        bad = dict(KOFFING, key="ja/E1-005", set_id="E1", local_id="005", name="奇妙な")
        a = cc.assess(c, bad, {"dexId": [43], "category": "Pokemon"})
        self.assertEqual((a["verdict"], a["rule"]), ("exact", "N+D"))
        self.assertEqual(a["name_correction"]["printed"], "ナゾノクサ")
        # Without TCGdex details there is nothing to corroborate the name difference.
        self.assertEqual(cc.assess(c, bad, None)["verdict"], "review")

    def test_pokedex_disagreement_goes_to_review_not_exact(self):
        c = mk([card("022", "Electrode", "22", [101], lang="ja")], {"X-022": "022"})
        a = cc.assess(c, dict(KOFFING, key="ja/X-022", local_id="022", name="Electrode"), {"dexId": [130], "category": "Pokemon"})
        self.assertEqual(a["verdict"], "review"); self.assertIn("Pokedex", a["review_reason"])

    def test_unnumbered_repeated_name_is_not_matched_by_ordinal(self):
        c = mk([card("no-025-a", "ピカチュウ", "No. 025", [25]), card("no-025-b", "ピカチュウ", "No. 025", [25])],
               {"PMCG1-020": "no-025-a"})
        me = dict(KOFFING, key="ja/PMCG1-020", set_id="PMCG1", local_id="020", name="ピカチュウ")
        sib = [dict(me, dexId=[25]), {"key": "ja/PMCG1-021", "name": "ピカチュウ", "local_id": "021", "dexId": [25]}]
        a = cc.assess(c, me, {"dexId": [25], "category": "Pokemon"}, sib)
        self.assertEqual(a["verdict"], "review"); self.assertIn("share this name", a["review_reason"])

    def test_unnumbered_unique_name_is_exact(self):
        c = mk([card("no-010", "キャタピー", "No. 010", [10])], {"PMCG1-002": "no-010"})
        me = dict(KOFFING, key="ja/PMCG1-002", set_id="PMCG1", local_id="002", name="キャタピー")
        a = cc.assess(c, me, {"dexId": [10], "category": "Pokemon"}, [dict(me, dexId=[10])])
        self.assertEqual((a["verdict"], a["rule"]), ("exact", "U+M"))

    def test_substitutions_are_rejected(self):
        en = mk([card("001", "ドガース", "001/055", [109], lang="en")], {"ADV1-001": "001"})
        self.assertIn("language", cc.assess(en, KOFFING, None)["conflicts"][0])
        other = mk([card("001", "ドガース", "001/055", [109], of_card="002")], {"ADV1-001": "001"})
        self.assertEqual(cc.assess(other, KOFFING, None)["verdict"], "reject")
        stamp = mk([card("001", "ドガース", "001/055", [109], variant="prerelease-stamp", role="stamp")], {"ADV1-001": "001"})
        self.assertEqual(cc.assess(stamp, KOFFING, None)["verdict"], "reject")
        nopic = mk([card("001", "ドガース", "001/055", [109], pic=None)], {"ADV1-001": "001"})
        self.assertEqual(cc.assess(nopic, KOFFING, None)["verdict"], "none")
        self.assertEqual(cc.assess(mk([], {}), KOFFING, None)["verdict"], "none")

def avif_like():
    return png(434, 606)

class PipelineTests(unittest.TestCase):
    def card(self):
        return {"key": "ja/ADV1-001", "lang": "ja", "set_id": "ADV1", "serie": "ADV", "local_id": "001", "name": "ドガース", "api_image": None}

    def test_exact_candidate_is_validated_and_accepted(self):
        url = cc.picture_url(PIC)
        net = FakeNet({url: ("image/avif", avif_like())})
        a = {"verdict": "exact", "rule": "N+M", "picture": PIC, "cc_set": "japanese/adv", "cc_card": "001",
             "cc_printed": "001/055", "cc_name": "ドガース", "photo_edition": "first_edition", "evidence": []}
        r = ir.resolve(net, self.card(), None, {}, None, None, lambda c: a)
        self.assertEqual((r["state"], r["source"], r["url"], r["depicts"]), ("ok", "cardcorpus", url, "1st-edition"))

    def test_review_candidate_is_not_shown(self):
        a = {"verdict": "review", "picture": PIC, "cc_set": "japanese/adv", "cc_card": "001", "review_reason": "name differs"}
        net = FakeNet({})
        r = ir.resolve(net, self.card(), None, {}, None, None, lambda c: a)
        self.assertEqual((r["state"], r["issue"]), ("review", "identity_review"))
        self.assertFalse(any("cardcorpus" in u for _, u in net.seen), "a review candidate is not fetched or published")

    def test_rate_limit_is_deferred_not_missing(self):
        url = cc.picture_url(PIC)
        a = {"verdict": "exact", "rule": "N+M", "picture": PIC, "cc_set": "s", "cc_card": "1", "evidence": []}
        r = ir.resolve(FakeNet({url: "503"}), self.card(), None, {}, None, None, lambda c: a)
        self.assertEqual((r["state"], r["issue"], r["category"]), ("unresolved", "deferred", "D"))

    def test_existing_good_image_is_never_replaced_by_a_candidate(self):
        prev = {"state": "ok", "source": "tcgdex", "url": "https://assets.tcgdex.net/ja/ADV/ADV1/001", "ext": "png", "high": 1, "fails": 0}
        a = {"verdict": "review", "picture": PIC, "cc_set": "s", "cc_card": "1"}
        r = ir.resolve(FakeNet({}), dict(self.card(), api_image=prev["url"]), prev, {}, None, None, lambda c: a)
        self.assertEqual((r["state"], r["source"]), ("ok", "tcgdex"))

class CircuitBreakerTests(unittest.TestCase):
    def test_rate_limits_open_the_circuit_per_host(self):
        net = ir.Net(1000)
        calls = []
        net._get = lambda url, accept, method: (calls.append(url), (429, {}, b""))[1]
        for _ in range(ir.Net.TRIP):
            net.get("https://img.cardcorpus.com/a")
        st, hd, _ = net.get("https://img.cardcorpus.com/b")
        self.assertEqual((st, hd.get("x-deferred")), (429, "circuit-open"))
        self.assertEqual(len(calls), ir.Net.TRIP, "no request is sent while the circuit is open")
        net._get = lambda url, accept, method: (200, {}, b"x")
        self.assertEqual(net.get("https://assets.tcgdex.net/x")[0], 200, "other hosts are unaffected")

if __name__ == "__main__":
    unittest.main()
