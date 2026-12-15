"""Create a scratch database with the Supabase stubs + all migrations (local job testing only)."""
import glob, os, sys, psycopg
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
admin = os.environ.get("PGURL", "dbname=postgres user=postgres host=/var/run/postgresql")
name = sys.argv[1] if len(sys.argv) > 1 else "pa_local"
with psycopg.connect(admin, autocommit=True) as c:
    c.execute(f"drop database if exists {name}"); c.execute(f"create database {name}")
with psycopg.connect(admin.replace("dbname=postgres", f"dbname={name}"), autocommit=True) as c:
    c.execute("create extension if not exists pgcrypto")
    c.execute("do $$ begin if not exists (select 1 from pg_roles where rolname='pa_ingest') then create role pa_ingest nologin; end if; end $$")
    c.execute(open(os.path.join(ROOT, "tests", "stub_supabase.sql")).read())
    for f in sorted(glob.glob(os.path.join(ROOT, "migrations", "*.sql"))):
        c.execute(open(f).read())
print("ready", name)
