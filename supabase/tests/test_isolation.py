"""Two-user isolation + catalog policy test against a scratch Postgres database.

Usage: python3 supabase/tests/test_isolation.py  (needs a local superuser connection; PGURL env optional)
Applies stub_supabase.sql, every migration in order, then checks RLS as user A, user B, anon and pa_ingest.
"""
import os, sys, uuid, glob, psycopg

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ADMIN = os.environ.get("PGURL", "dbname=postgres user=postgres host=/var/run/postgresql")
DB = "pa_isolation_test"

def main():
    with psycopg.connect(ADMIN, autocommit=True) as c:
        c.execute(f"drop database if exists {DB}")
        c.execute(f"create database {DB}")
    url = ADMIN.replace("dbname=postgres", f"dbname={DB}")
    with psycopg.connect(url, autocommit=True) as c:
        c.execute("create extension if not exists pgcrypto")
        c.execute("do $$ begin if not exists (select 1 from pg_roles where rolname='pa_ingest') then create role pa_ingest nologin; end if; end $$")
        c.execute(open(os.path.join(ROOT, "tests", "stub_supabase.sql")).read())
        for f in sorted(glob.glob(os.path.join(ROOT, "migrations", "*.sql"))):
            c.execute(open(f).read())
        a, b = uuid.uuid4(), uuid.uuid4()
        c.execute("insert into auth.users (id,email) values (%s,'a@example.test'),(%s,'b@example.test')", (a, b))
        # seed catalog: one physical card, one digital (Pocket) card
        c.execute("""insert into catalog_series (id,lang,provider_id,name,is_physical,policy_status) values
            ('en:sv','en','sv','Scarlet & Violet',true,'physical'),('en:tcgp','en','tcgp','Pokémon TCG Pocket',false,'digital_excluded')""")
        c.execute("""insert into catalog_sets (id,lang,series_id,provider_id,name,is_physical) values
            ('en:sv01','en','en:sv','sv01','Scarlet & Violet',true),('en:A1','en','en:tcgp','A1','Genetic Apex',false)""")
        c.execute("""insert into catalog_cards (id,lang,set_id,provider_card_id,local_id,name,is_physical) values
            ('en/sv01-001','en','en:sv01','sv01-001','001','Pineco',true),('en/A1-001','en','en:A1','A1-001','001','Bulbasaur',false)""")

    def as_user(uid, sql, params=()):
        with psycopg.connect(url) as c:
            c.execute("set role authenticated")
            c.execute("select set_config('request.jwt.claims', %s, true)", (f'{{"sub":"{uid}","role":"authenticated"}}',))
            cur = c.execute(sql, params)
            rows = cur.fetchall() if cur.description else None
            c.commit()
            return rows

    def as_role(role, sql, params=()):
        with psycopg.connect(url) as c:
            c.execute(f"set role {role}")
            cur = c.execute(sql, params)
            rows = cur.fetchall() if cur.description else None
            c.commit()
            return rows

    def expect_fail(fn, *args):
        try:
            fn(*args)
        except psycopg.Error:
            return True
        return False

    results = []
    def check(name, ok):
        results.append((name, ok)); print(("PASS " if ok else "FAIL ") + name)

    ha, hb = uuid.uuid4(), uuid.uuid4()
    as_user(a, "insert into holdings (id,user_id,card_id,variant_key,quantity,condition) values (%s,%s,'en/sv01-001','normal',2,'NM')", (ha, a))
    as_user(b, "insert into holdings (id,user_id,card_id,variant_key,quantity,condition) values (%s,%s,'en/sv01-001','holo',1,'LP')", (hb, b))
    check("A sees only A's holdings", as_user(a, "select id from holdings") == [(ha,)])
    check("B sees only B's holdings", as_user(b, "select id from holdings") == [(hb,)])
    check("A cannot insert a holding owned by B",
          expect_fail(as_user, a, "insert into holdings (id,user_id,card_id,variant_key,quantity,condition) values (%s,%s,'x','normal',1,'NM')", (uuid.uuid4(), b)))
    as_user(a, "update holdings set quantity=99 where id=%s", (hb,))
    check("A's update of B's holding affects nothing", as_user(b, "select quantity from holdings where id=%s", (hb,)) == [(1,)])
    as_user(a, "delete from holdings where id=%s", (hb,))
    check("A's delete of B's holding affects nothing", as_user(b, "select count(*) from holdings") == [(1,)])
    check("A cannot reassign own holding to B",
          expect_fail(as_user, a, "update holdings set user_id=%s where id=%s", (b, ha)))
    check("anon cannot read holdings", expect_fail(as_role, "anon", "select * from holdings"))
    # profiles created by trigger, isolated
    check("profile auto-created + A sees one profile", as_user(a, "select user_id from profiles") == [(a,)])
    # lists / entries cross-owner
    la, lb = uuid.uuid4(), uuid.uuid4()
    as_user(a, "insert into lists (id,user_id,name,kind) values (%s,%s,'A list','manual')", (la, a))
    as_user(b, "insert into lists (id,user_id,name,kind) values (%s,%s,'B list','manual')", (lb, b))
    check("A cannot add entry to B's list",
          expect_fail(as_user, a, "insert into list_entries (id,user_id,list_id,card_id) values (%s,%s,%s,'x')", (uuid.uuid4(), a, lb)))
    # storage paths
    as_user(a, "insert into storage.objects (bucket_id,name) values ('user-media', %s)", (f"{a}/avatar-1.jpg",))
    check("A cannot upload into B's folder",
          expect_fail(as_user, a, "insert into storage.objects (bucket_id,name) values ('user-media', %s)", (f"{b}/avatar-1.jpg",)))
    check("B cannot see A's avatar object", as_user(b, "select count(*) from storage.objects") == [(0,)])
    # catalog policy
    check("anon sees physical card only", as_role("anon", "select id from catalog_cards order by id") == [("en/sv01-001",)])
    check("anon cannot see digital Pocket series", as_role("anon", "select id from catalog_series") == [("en:sv",)])
    check("authenticated cannot write catalog",
          expect_fail(as_user, a, "insert into catalog_series (id,lang,provider_id,name,is_physical) values ('en:x','en','x','x',true)"))
    check("pa_ingest can write catalog", as_role("pa_ingest", "update catalog_cards set rarity='Common' where id='en/sv01-001' returning id") == [("en/sv01-001",)])
    check("pa_ingest cannot read private holdings", expect_fail(as_role, "pa_ingest", "select * from holdings"))
    check("pa_ingest sees watched cards without user ids",
          as_role("pa_ingest", "select * from watched_card_ids()") == [("en/sv01-001",)])
    check("authenticated cannot call watched_card_ids", expect_fail(as_user, a, "select * from watched_card_ids()"))
    check("data_status readable by anon", len(as_role("anon", "select * from data_status")) == 1)

    failed = [n for n, ok in results if not ok]
    print(f"\n{len(results)-len(failed)}/{len(results)} passed")
    sys.exit(1 if failed else 0)

if __name__ == "__main__":
    main()
