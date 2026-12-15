"""Fixture-driven acceptance tests for the maintenance jobs (docs/ACCEPTANCE.md, tests 2-6, 8, 11, 15, 17).

Runs the real job code against a scratch Postgres database built from the Supabase migrations, with the
TCGdex provider replaced by an in-process fixture. No network, no secrets, deterministic.
Needs PGURL (an admin connection string); skipped otherwise.
"""
from __future__ import annotations
import copy, os, subprocess, sys, unittest

PGURL = os.environ.get("PGURL")
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.dirname(HERE))

try:
    import psycopg
except ImportError:  # pragma: no cover
    psycopg = None

DB = "pa_acceptance"

def card(cid, local, name, image=True):
    return {"id": cid, "localId": local, "name": name, **({"image": f"https://assets.tcgdex.net/en/base/base1/{local}"} if image else {})}

def pricing(updated, market, cm_trend=None):
    p = {"tcgplayer": {"unit": "USD", "updated": updated, "holofoil": {"productId": 42, "marketPrice": market, "lowPrice": market * 0.8}}}
    if cm_trend is not None:
        p["cardmarket"] = {"unit": "EUR", "updated": updated, "idProduct": 660224, "trend": cm_trend}
    return p

def fixture():
    return {
        "en/series": [{"id": "base", "name": "Base"}, {"id": "tcgp", "name": "Pokémon TCG Pocket"}],
        "en/sets": [{"id": "base1", "name": "Base Set"}, {"id": "base2", "name": "Jungle"}, {"id": "A1", "name": "Genetic Apex"}],
        "en/sets/base1": {"id": "base1", "name": "Base Set", "serie": {"id": "base", "name": "Base"}, "cardCount": {"total": 3, "official": 3},
                          "cards": [card("base1-4", "4", "Charizard"), card("base1-2", "2", "Blastoise"), card("base1-3", "3", "Chansey", image=False)]},
        "en/sets/base2": {"id": "base2", "name": "Jungle", "serie": {"id": "base", "name": "Base"}, "cardCount": {"total": 1, "official": 1},
                          "cards": [card("base2-1", "1", "Clefable")]},
        "en/sets/A1": {"id": "A1", "name": "Genetic Apex", "serie": {"id": "tcgp", "name": "Pokémon TCG Pocket"}, "cardCount": {"total": 1},
                       "cards": [card("A1-1", "1", "Bulbasaur")]},
        "en/cards/base1-4": {"id": "base1-4", "name": "Charizard", "illustrator": "Mitsuhiro Arita", "variants_detailed": [
            {"type": "holo", "subtype": "unlimited", "pricing": pricing("2026-12-01T10:00:00.592Z", 350.0, 300.0)},
            {"type": "holo", "subtype": "shadowless", "stamp": ["1st-edition"], "pricing": pricing("2026-12-01T10:00:00.592Z", 9000.0)},
        ]},
        "en/cards/base1-2": {"id": "base1-2", "name": "Blastoise", "variants_detailed": [
            {"type": "holo", "subtype": "unlimited", "pricing": pricing("2026-12-01T10:00:00Z", 120.0)}]},
    }

class FakeProvider:
    def __init__(self, data):
        self.data, self.down = data, set()
    def __call__(self, url, budget=None):
        if budget is not None and not budget.spend():
            raise RuntimeError("request budget exhausted")
        key = url.split("/v2/", 1)[1]
        if key in self.down:
            from pa_sync.common import HTTPError
            raise HTTPError(503, url)
        return copy.deepcopy(self.data.get(key))

@unittest.skipUnless(PGURL and psycopg, "PGURL not set")
class AcceptanceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        subprocess.run([sys.executable, os.path.join(ROOT, "supabase", "tests", "make_local_db.py"), DB],
                       check=True, env={**os.environ, "PGURL": PGURL}, stdout=subprocess.DEVNULL)
        os.environ["SUPABASE_DB_URL"] = PGURL.replace("dbname=postgres", f"dbname={DB}")
        from pa_sync import catalog_sync, price_sync, history_backfill
        cls.cs, cls.ps, cls.hb = catalog_sync, price_sync, history_backfill
        cls.provider = FakeProvider(fixture())
        catalog_sync.get_json = cls.provider
        price_sync.get_json = cls.provider
        cls.conn = psycopg.connect(os.environ["SUPABASE_DB_URL"], autocommit=True)

    def q(self, sql, *args):
        cur = self.conn.execute(sql, args)
        return cur.fetchall() if cur.description else []

    def catalog(self, *extra):
        self.cs.main(["--langs", "en", "--details", *extra])

    def prices(self, today, cards="en/base1-4,en/base1-2"):
        os.environ["PA_TODAY"] = today
        try:
            self.ps.main(["--cards", cards])
        finally:
            os.environ.pop("PA_TODAY", None)

    def test_01_import_idempotent_and_pocket_excluded(self):
        self.catalog()
        self.catalog()  # test 2: same input twice
        (n, dup), = self.q("select count(*), count(*) - count(distinct id) from catalog_cards")
        self.assertEqual(n, 5); self.assertEqual(dup, 0)
        # test 11: Pocket stays excluded (stored, flagged non-physical, invisible to the app's physical views)
        self.assertEqual(self.q("select is_physical from catalog_cards where id='en/A1-1'"), [(False,)])
        self.assertEqual(self.q("select cards_total from data_status"), [(4,)])
        # variants come only from the source list (2 for Charizard, not edition x finish)
        self.assertEqual(self.q("select count(*) from card_variants where card_id='en/base1-4'"), [(2,)])
        # missing image recorded honestly, card kept
        self.assertEqual(self.q("select image_status from catalog_cards where id='en/base1-3'"), [("missing",)])
        runs = self.q("select status from ingestion_runs where job='catalog-sync' order by started_at")
        self.assertTrue(all(r[0] == "succeeded" for r in runs), runs)  # test 1: persisted run summary

    def test_02_resume_after_budget_stop(self):
        before = self.q("select count(*) from catalog_cards where archived_at is null")[0][0]
        # series + sets + base1 + 3 details = budget stops before base2
        self.catalog("--max-requests", "6")
        cp = self.q("select checkpoint from ingestion_runs where job='catalog-sync' order by started_at desc limit 1")[0][0]
        self.assertIn("en:resume_at", cp)
        self.assertEqual(self.q("select count(*) from catalog_cards where archived_at is null")[0][0], before)  # nothing lost
        self.catalog()  # resumes from checkpoint
        self.assertEqual(self.q("select count(*) from catalog_cards where archived_at is null")[0][0], before)
        self.assertEqual(self.q("select value from sync_checkpoints where job='catalog-sync' and key='en:sets_done'"), [([],)])

    def test_03_shrink_guard_quarantines(self):
        data = self.provider.data
        saved = data["en/sets/base1"]["cards"]
        data["en/sets/base1"]["cards"] = saved[:1]  # upstream glitch drops 2 of 3 cards
        try:
            self.catalog("--sets", "base1")
        finally:
            data["en/sets/base1"]["cards"] = saved
        self.assertEqual(self.q("select count(*) from catalog_cards where set_id='en:base1' and archived_at is null"), [(3,)])
        self.assertEqual(self.q("select status from catalog_versions order by version desc limit 1"), [("partial",)])

    def test_04_daily_loop_with_test_clock(self):
        # test 17: day 1 observe, day 2 nothing new (only retrieval), day 3 price moves; then a gap is carried forward
        self.prices("2026-12-01T12:00:00Z")
        n1 = self.q("select count(*) from price_observations")[0][0]
        self.prices("2026-12-02T12:00:00Z")  # same source_updated_at -> no new observation (test 5)
        self.assertEqual(self.q("select count(*) from price_observations")[0][0], n1)
        src = self.q("""select max(n) from (select count(distinct source_updated_at) n from price_observations
                         group by variant_id, provider, quote_type) t""")
        self.assertEqual(src, [(1,)], "source_updated_at must not advance when only retrieval time changes")
        v = self.provider.data["en/cards/base1-4"]["variants_detailed"][0]
        v["pricing"] = pricing("2026-12-04T09:00:00Z", 365.0, 310.0)
        self.prices("2026-12-04T12:00:00Z")
        self.assertGreater(self.q("select count(*) from price_observations")[0][0], n1)
        os.environ["PA_TODAY"] = "2026-12-04"
        try:
            self.hb.main(["--days", "10"])
        finally:
            os.environ.pop("PA_TODAY", None)
        rows = self.q("""select day::text, amount_minor, carried_forward from price_daily_snapshots
                         where variant_id='en/base1-4#holo|unlimited|-|-|standard' and provider='tcgplayer' and quote_type='market:holofoil'
                         order by day""")
        self.assertEqual([r[0] for r in rows], ["2026-12-01", "2026-12-02", "2026-12-03", "2026-12-04"])
        self.assertEqual(rows[0][1], 35000); self.assertEqual(rows[-1][1], 36500)
        self.assertTrue(rows[2][2], "gap day must be marked carried-forward, not presented as a fresh quote")
        self.assertEqual(self.q("select count(*) from price_daily_snapshots where day < '2026-12-01'"), [(0,)])  # no fake backfill

    def test_05_variant_price_isolation(self):
        # test 6: 1st Edition and Unlimited holo never share a quote
        rows = dict(self.q("""select v.variant_key, o.amount_minor from price_observations o join card_variants v on v.id=o.variant_id
                              where v.card_id='en/base1-4' and o.quote_type='market:holofoil' and o.source_updated_at < '2026-12-02'"""))
        self.assertEqual(rows["holo|shadowless|1st-edition|-|standard"], 900000)
        self.assertEqual(rows["holo|unlimited|-|-|standard"], 35000)

    def test_06_provider_down_and_malformed(self):
        # test 4 + 15: one card's provider call fails, another has a malformed amount; the rest keeps working
        before = self.q("select count(*) from price_observations")[0][0]
        self.provider.down.add("cards/base1-4".join(["en/", ""]))
        self.provider.data["en/cards/base1-2"]["variants_detailed"][0]["pricing"] = {
            "tcgplayer": {"unit": "USD", "updated": "2026-12-05T00:00:00Z", "holofoil": {"marketPrice": "n/a", "lowPrice": 99.5}}}
        try:
            self.prices("2026-12-05T12:00:00Z")
        finally:
            self.provider.down.clear()
        run = self.q("select status, failed, skipped from ingestion_runs where job='price-sync' order by started_at desc limit 1")[0]
        self.assertEqual(run[0], "partial"); self.assertEqual(run[1], 1); self.assertGreaterEqual(run[2], 1)
        self.assertEqual(self.q("select count(*) from price_observations")[0][0], before + 1)  # only the valid low price
        self.assertEqual(self.q("select state from source_health where source='tcgdex-pricing'"), [("partial",)])
        self.assertEqual(self.q("select state from source_health where source='sold-listings'"), [("setup_required",)])
        self.assertEqual(self.q("select count(*) from sale_records"), [(0,)])  # test 7: no invented sales

    def test_07_lock_prevents_overlap(self):
        self.q("insert into job_locks (job, run_id, expires_at) values ('price-sync', gen_random_uuid(), now() + interval '5 minutes')")
        try:
            self.prices("2026-12-06T12:00:00Z")
            self.assertEqual(self.q("select status from ingestion_runs where job='price-sync' order by started_at desc limit 1"), [("skipped",)])
        finally:
            self.q("delete from job_locks where job='price-sync'")

    @classmethod
    def tearDownClass(cls):
        cls.conn.close()

if __name__ == "__main__":
    unittest.main(verbosity=2)
