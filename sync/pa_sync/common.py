"""Shared plumbing: config, HTTP with retry/backoff, DB, locks, run records, budgets, safe logging."""
from __future__ import annotations
import json, os, re, sys, time, uuid, random, urllib.request, urllib.error, contextlib
from dataclasses import dataclass, field
from datetime import datetime, timezone

USER_AGENT = "PocketArchive-Sync/1.0 (+https://github.com/SensiZukini/pocket-archive)"
TCGDEX = os.environ.get("TCGDEX_BASE", "https://api.tcgdex.net/v2")

_SECRET_RE = re.compile(r"(postgres(?:ql)?://[^:/\s]+:)[^@\s]+@|((?:key|token|apikey|password)=)[^&\s]+", re.I)

def scrub(text: str) -> str:
    """Remove credentials from anything we print (DB URLs, query-string keys)."""
    return _SECRET_RE.sub(lambda m: (m.group(1) or m.group(2)) + "***" + ("@" if m.group(1) else ""), str(text))

def log(msg: str, **kv):
    extra = " ".join(f"{k}={scrub(v)}" for k, v in kv.items())
    print(f"[{datetime.now(timezone.utc).strftime('%H:%M:%S')}] {scrub(msg)} {extra}".rstrip(), flush=True)

def now() -> datetime:
    return datetime.now(timezone.utc)

class Budget:
    """Hard caps per run so a job can never run away (requests, seconds)."""
    def __init__(self, max_requests: int, max_seconds: int):
        self.max_requests, self.max_seconds = max_requests, max_seconds
        self.requests, self.t0 = 0, time.monotonic()
    def spend(self) -> bool:
        if self.exhausted(): return False
        self.requests += 1
        return True
    def exhausted(self) -> bool:
        return self.requests >= self.max_requests or (time.monotonic() - self.t0) >= self.max_seconds

class HTTPError(Exception):
    def __init__(self, status, url):
        super().__init__(f"HTTP {status}"); self.status, self.url = status, url

def http_get(url: str, budget: Budget | None = None, accept: str = "application/json",
             retries: int = 4, timeout: int = 30, max_bytes: int = 15_000_000) -> tuple[int, dict, bytes]:
    """GET with exponential backoff on 429/5xx/network errors. Returns (status, headers, body)."""
    for attempt in range(retries + 1):
        if budget is not None and not budget.spend():
            raise RuntimeError("request budget exhausted")
        req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT, "Accept": accept})
        try:
            with urllib.request.urlopen(req, timeout=timeout) as r:
                body = r.read(max_bytes + 1)
                return r.status, {k.lower(): v for k, v in r.headers.items()}, body
        except urllib.error.HTTPError as e:
            if e.code in (429, 500, 502, 503, 504) and attempt < retries:
                wait = float(e.headers.get("Retry-After") or 0) or (2 ** attempt + random.random())
                time.sleep(min(wait, 60)); continue
            return e.code, {k.lower(): v for k, v in (e.headers or {}).items()}, b""
        except (urllib.error.URLError, TimeoutError, ConnectionError):
            if attempt < retries:
                time.sleep(2 ** attempt + random.random()); continue
            raise
    raise RuntimeError("unreachable")

def get_json(url: str, budget: Budget | None = None):
    status, _, body = http_get(url, budget)
    if status == 404: return None
    if status != 200: raise HTTPError(status, url)
    return json.loads(body)

# ───────────── Database ─────────────

def db_url() -> str | None:
    return os.environ.get("SUPABASE_DB_URL") or os.environ.get("PA_DB_URL")

def connect():
    import psycopg
    url = db_url()
    if not url:
        raise SetupRequired("SUPABASE_DB_URL is not set")
    return psycopg.connect(url, autocommit=False)

class SetupRequired(Exception):
    pass

@dataclass
class Run:
    job: str
    source: str
    scope: str = ""
    dry_run: bool = False
    id: uuid.UUID = field(default_factory=uuid.uuid4)
    attempted: int = 0
    updated: int = 0
    skipped: int = 0
    failed: int = 0
    checkpoint: dict = field(default_factory=dict)
    status: str = "running"
    error: str | None = None
    published_version: int | None = None

@contextlib.contextmanager
def job_run(conn, job: str, source: str, scope: str, dry_run: bool, lock_minutes: int = 120):
    """Acquire the job lock, record an ingestion_runs row, always release + finalise."""
    run = Run(job=job, source=source, scope=scope, dry_run=dry_run)
    trigger = os.environ.get("GITHUB_EVENT_NAME", "manual")
    with conn.cursor() as cur:
        cur.execute("delete from job_locks where job=%s and expires_at < now()", (job,))
        cur.execute("insert into job_locks (job, run_id, expires_at) values (%s,%s, now() + make_interval(mins => %s)) "
                    "on conflict (job) do nothing returning run_id", (job, run.id, lock_minutes))
        got = cur.fetchone()
        cur.execute("insert into ingestion_runs (id, job, source, scope, trigger, dry_run, status) values (%s,%s,%s,%s,%s,%s,%s)",
                    (run.id, job, source, scope, trigger, dry_run, "running" if got else "skipped"))
        if not got:
            cur.execute("update ingestion_runs set finished_at=now(), error='another run holds the lock' where id=%s", (run.id,))
        conn.commit()
    if not got:
        log(f"{job}: another run holds the lock; skipping")
        run.status = "skipped"
        yield None
        return
    try:
        yield run
        if run.status == "running":
            run.status = "partial" if run.failed else "succeeded"
    except Exception as e:  # record, then re-raise
        conn.rollback()
        run.status, run.error = "failed", scrub(repr(e))[:2000]
        raise
    finally:
        with conn.cursor() as cur:
            cur.execute("""update ingestion_runs set status=%s, finished_at=now(), attempted=%s, updated=%s, skipped=%s,
                           failed=%s, checkpoint=%s, error=%s, published_version=%s where id=%s""",
                        (run.status, run.attempted, run.updated, run.skipped, run.failed, json.dumps(run.checkpoint),
                         run.error, run.published_version, run.id))
            cur.execute("delete from job_locks where job=%s and run_id=%s", (job, run.id))
            conn.commit()
        log(f"{job} finished", status=run.status, attempted=run.attempted, updated=run.updated, failed=run.failed)

def set_health(conn, source: str, state: str, detail: str = "", success: bool = False, every: str | None = None):
    with conn.cursor() as cur:
        cur.execute("""insert into source_health (source, state, last_attempt_at, last_success_at, expected_every, detail, updated_at)
                       values (%s,%s,now(), case when %s then now() end, %s::interval, %s, now())
                       on conflict (source) do update set state=excluded.state, last_attempt_at=now(),
                         last_success_at=coalesce(case when %s then now() end, source_health.last_success_at),
                         expected_every=coalesce(excluded.expected_every, source_health.expected_every),
                         detail=excluded.detail, updated_at=now()""",
                    (source, state, success, every, detail[:1000], success))

def get_checkpoint(conn, job: str, key: str, default=None):
    with conn.cursor() as cur:
        cur.execute("select value from sync_checkpoints where job=%s and key=%s", (job, key))
        row = cur.fetchone()
        return row[0] if row else default

def put_checkpoint(conn, job: str, key: str, value):
    with conn.cursor() as cur:
        cur.execute("""insert into sync_checkpoints (job,key,value,updated_at) values (%s,%s,%s,now())
                       on conflict (job,key) do update set value=excluded.value, updated_at=now()""",
                    (job, key, json.dumps(value)))

def setup_required_exit(job: str, why: str):
    """Missing secrets is a normal, explained state, not a crash."""
    msg = f"{job}: Setup Required — {why}. See docs/SETUP.md."
    print(msg)
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a") as f:
            f.write(f"### Setup Required\n{why}. Follow docs/SETUP.md to create the Supabase project and add the repository secret.\n")
    sys.exit(0)
