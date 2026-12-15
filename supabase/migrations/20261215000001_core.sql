-- Pocket Archive core schema (Supabase / Postgres 15+).
-- Shared catalog + price data is public-read and written only by the ingestion role.
-- Private collection data is owned per user and protected by row-level security.

create extension if not exists pgcrypto;

-- Machine role used by GitHub Actions jobs (least privilege: shared tables only).
-- Give it a login + password once in the Supabase SQL editor (see docs/SETUP.md).
do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'pa_ingest') then
    create role pa_ingest nologin;
  end if;
end $$;

-- ───────────────────────── Shared catalog ─────────────────────────

create table public.catalog_series (
  id            text primary key,                 -- "<lang>:<provider id>"
  lang          text not null check (lang in ('en','ja')),
  provider      text not null default 'tcgdex',
  provider_id   text not null,
  name          text not null,
  logo          text,
  sort_order    int not null default 0,
  is_physical   boolean not null,
  policy_status text not null default 'physical'
                check (policy_status in ('physical','digital_excluded','needs_review')),
  policy_note   text,
  first_seen_at timestamptz not null default now(),
  last_seen_at  timestamptz not null default now(),
  archived_at   timestamptz,
  unique (lang, provider, provider_id)
);

create table public.catalog_sets (
  id                  text primary key,          -- "<lang>:<provider set id>"
  lang                text not null check (lang in ('en','ja')),
  series_id           text not null references public.catalog_series(id),
  provider_id         text not null,
  name                text not null,
  logo                text,
  symbol              text,
  release_date        date,
  count_total         int,
  count_official      int,
  cards_in_source     int not null default 0,
  is_physical         boolean not null,
  coverage_status     text not null default 'complete'
                      check (coverage_status in ('complete','partial','empty','upcoming')),
  story               text,                      -- source-backed release explanation (curated)
  story_source        text,
  first_seen_at       timestamptz not null default now(),
  last_seen_at        timestamptz not null default now(),
  archived_at         timestamptz
);
create index on public.catalog_sets (series_id);
create index on public.catalog_sets (lang, release_date);

create table public.catalog_cards (
  id               text primary key,             -- "<lang>/<provider card id>" (same key the app uses)
  lang             text not null check (lang in ('en','ja')),
  set_id           text not null references public.catalog_sets(id),
  provider_card_id text not null,
  local_id         text not null,
  name             text not null,
  category         text,
  rarity           text,
  illustrator      text,
  illustrator_key  text,                         -- normalized (case/space/punctuation only)
  dex_ids          int[] not null default '{}',
  hp               int,
  types            text[] not null default '{}',
  stage            text,
  detail           jsonb not null default '{}',  -- attacks, abilities, weaknesses... as supplied
  image_base       text,                         -- resolved image (without size suffix for tcgdex)
  image_source     text check (image_source in ('tcgdex','pokemontcg-data')),
  image_status     text not null default 'missing'
                   check (image_status in ('ok','missing','failed','unverified')),
  image_note       text,
  is_physical      boolean not null,
  content_hash     text,                         -- change detection
  first_seen_at    timestamptz not null default now(),
  last_seen_at     timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  archived_at      timestamptz,                  -- upstream removal: soft archive, never delete
  catalog_version  int
);
create index on public.catalog_cards (set_id);
create index on public.catalog_cards using gin (dex_ids);
create index on public.catalog_cards (illustrator_key);
create index on public.catalog_cards (lang, name);
create index on public.catalog_cards (image_status) where image_status <> 'ok';

-- One row per verified collectible variant of a printing (edition × finish × distribution).
-- Only combinations supplied by the source are stored; nothing is generated as a cartesian product.
create table public.card_variants (
  id                     text primary key,       -- card_id || '#' || variant_key
  card_id                text not null references public.catalog_cards(id),
  variant_key            text not null,          -- e.g. "holo|unlimited|-|-|standard", legacy "normal"
  finish                 text not null,          -- normal | holo | reverse | ... as supplied
  edition                text,                   -- 1st-edition | unlimited | shadowless | null (not applicable/unknown)
  subtype                text,
  stamps                 text[] not null default '{}',
  foil                   text,
  size                   text,
  source                 text not null check (source in ('variants_detailed','legacy_flags','curated')),
  tcgplayer_product_id   int,
  cardmarket_product_id  int,
  first_seen_at          timestamptz not null default now(),
  last_seen_at           timestamptz not null default now(),
  archived_at            timestamptz,
  unique (card_id, variant_key)
);
create index on public.card_variants (card_id);

create table public.catalog_versions (
  version        serial primary key,
  published_at   timestamptz not null default now(),
  run_id         uuid,
  scope          text not null,
  cards_total    int not null,
  sets_total     int not null,
  images_missing int not null,
  change_report  jsonb not null default '{}',
  status         text not null check (status in ('published','partial'))
);

create table public.image_audit (
  card_id      text not null references public.catalog_cards(id),
  url          text not null,
  status       text not null check (status in ('ok','http_error','not_image','too_small','blank','placeholder','decode_error','timeout')),
  http_status  int,
  content_type text,
  bytes        int,
  width        int,
  height       int,
  sha256       text,
  failure      text,
  checked_at   timestamptz not null default now(),
  primary key (card_id, url)
);

-- ───────────────────────── Prices ─────────────────────────

create table public.price_observations (
  id                 bigserial primary key,
  variant_id         text not null references public.card_variants(id),
  provider           text not null,              -- tcgplayer | cardmarket (via tcgdex)
  quote_type         text not null,              -- market | mid | low | trend | avg30 ... (aggregate estimates, NOT sales)
  condition_context  text not null default 'raw-nm-aggregate',
  currency           char(3) not null,
  amount_minor       bigint,                     -- null = provider explicitly had no value
  source_product_id  text,
  source_updated_at  timestamptz,                -- when the PROVIDER updated it
  retrieved_at       timestamptz not null default now(), -- when we fetched it (first time seen)
  last_checked_at    timestamptz not null default now(),
  provenance         jsonb not null default '{}',
  status             text not null default 'valid' check (status in ('valid','excluded','corrected')),
  unique (variant_id, provider, quote_type, condition_context, source_updated_at)
);
create index on public.price_observations (variant_id, provider, quote_type, source_updated_at desc);

create table public.price_daily_snapshots (
  variant_id        text not null references public.card_variants(id),
  provider          text not null,
  quote_type        text not null,
  condition_context text not null default 'raw-nm-aggregate',
  day               date not null,
  currency          char(3) not null,
  amount_minor      bigint,
  observation_id    bigint references public.price_observations(id),
  source_updated_at timestamptz,
  carried_forward   boolean not null default false, -- true: no new provider update that day
  primary key (variant_id, provider, quote_type, condition_context, day)
);

-- Individual completed sales. Empty until an authorized transaction-level feed is configured.
create table public.sale_records (
  provider           text not null,
  transaction_id     text not null,
  variant_id         text references public.card_variants(id),
  sold_at            timestamptz not null,
  amount_minor       bigint not null,
  currency           char(3) not null,
  condition          text,
  grade              text,
  shipping_included  boolean,
  sale_type          text,
  url                text,
  uncertainty        text,
  ingested_at        timestamptz not null default now(),
  primary key (provider, transaction_id)
);

create table public.fx_rates (
  day       date not null,
  base      char(3) not null,
  quote     char(3) not null,
  rate      numeric(18,8) not null,
  source    text not null,
  primary key (day, base, quote, source)
);

-- ───────────────────────── Operations ─────────────────────────

create table public.ingestion_runs (
  id                 uuid primary key default gen_random_uuid(),
  job                text not null,
  source             text not null,
  scope              text,
  trigger            text,
  dry_run            boolean not null default false,
  status             text not null check (status in ('running','succeeded','partial','failed','quarantined','skipped')),
  started_at         timestamptz not null default now(),
  finished_at        timestamptz,
  attempted          int not null default 0,
  updated            int not null default 0,
  skipped            int not null default 0,
  failed             int not null default 0,
  checkpoint         jsonb,
  published_version  int,
  error              text
);
create index on public.ingestion_runs (job, started_at desc);

create table public.job_locks (
  job        text primary key,
  run_id     uuid not null,
  expires_at timestamptz not null
);

create table public.sync_checkpoints (
  job        text not null,
  key        text not null,
  value      jsonb not null,
  updated_at timestamptz not null default now(),
  primary key (job, key)
);

create table public.catalog_stage (
  run_id     uuid not null,
  lang       text not null,
  set_id     text not null,
  payload    jsonb not null,
  fetched_at timestamptz not null default now(),
  primary key (run_id, lang, set_id)
);

create table public.source_health (
  source          text primary key,
  state           text not null check (state in ('ok','stale','partial','unavailable','setup_required')),
  last_success_at timestamptz,
  last_attempt_at timestamptz,
  expected_every  interval,
  detail          text,
  updated_at      timestamptz not null default now()
);

-- Public, app-facing summary for the Data Status screen.
create view public.data_status with (security_invoker = true) as
select
  (select max(version) from public.catalog_versions where status = 'published') as catalog_version,
  (select max(published_at) from public.catalog_versions) as catalog_published_at,
  (select max(finished_at) from public.ingestion_runs where job = 'catalog-sync' and status in ('succeeded','partial')) as last_catalog_check,
  (select max(finished_at) from public.ingestion_runs where job = 'price-sync' and status in ('succeeded','partial')) as last_price_sync,
  (select min(day) from public.price_daily_snapshots) as history_starts,
  (select count(*) from public.catalog_cards where is_physical and archived_at is null) as cards_total,
  (select count(*) from public.catalog_cards where is_physical and archived_at is null and image_status <> 'ok') as images_missing;

-- Artist directory (published catalog, physical only). Refreshed by catalog-sync.
create materialized view public.artist_index as
select illustrator_key,
       min(illustrator) as display_name,
       array_agg(distinct illustrator) as credited_as,
       count(*) as printings,
       count(distinct (name, dex_ids)) as distinct_name_species,
       count(*) filter (where lang = 'en') as en_printings,
       count(*) filter (where lang = 'ja') as ja_printings,
       (array_agg(image_base order by (image_status = 'ok') desc, first_seen_at) filter (where image_status = 'ok'))[1:6] as sample_images
from public.catalog_cards
where is_physical and archived_at is null and illustrator_key is not null and illustrator_key <> ''
group by illustrator_key;
create unique index on public.artist_index (illustrator_key);

-- ───────────────────────── Private, per-user ─────────────────────────

create table public.profiles (
  user_id            uuid primary key references auth.users(id) on delete cascade,
  display_name       text not null default 'Collector' check (char_length(display_name) between 1 and 60),
  handle             text unique check (handle ~ '^[a-z0-9_]{3,24}$'),
  bio                text check (char_length(bio) <= 280),
  avatar_path        text,          -- storage object path inside bucket user-media: "<uid>/avatar-<n>.jpg"
  banner_path        text,
  preferred_language text not null default 'both' check (preferred_language in ('en','ja','both')),
  settings           jsonb not null default '{}',
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now()
);

create table public.holdings (
  id             uuid primary key,
  user_id        uuid not null default auth.uid() references auth.users(id) on delete cascade,
  card_id        text not null,           -- not an FK: holdings survive catalog archival
  variant_key    text not null,
  quantity       int not null check (quantity > 0),
  condition      text not null,
  graded         boolean not null default false,
  grading_company text, grade text, cert_number text,
  purchase_minor bigint, purchase_currency char(3),
  acquired_at    date, seller text, location text, notes text,
  disposed       boolean not null default false,
  upgrade_wanted boolean not null default false,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  deleted_at     timestamptz
);
create index on public.holdings (user_id, card_id);

create table public.lists (
  id          uuid primary key,
  user_id     uuid not null default auth.uid() references auth.users(id) on delete cascade,
  name        text not null,
  kind        text not null,
  rule        jsonb not null default '{}',
  favorite    boolean not null default false,
  notes       text,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table public.list_entries (
  id          uuid primary key,
  user_id     uuid not null default auth.uid() references auth.users(id) on delete cascade,
  list_id     uuid not null references public.lists(id) on delete cascade,
  card_id     text not null,
  variant_key text,
  desired_quantity int not null default 1,
  target_minor bigint, target_currency char(3),
  priority    int not null default 2,
  notes       text,
  created_at  timestamptz not null default now()
);

create table public.binders (
  id          uuid primary key,
  user_id     uuid not null default auth.uid() references auth.users(id) on delete cascade,
  name        text not null,
  layout      jsonb not null,          -- columns/rows/slots/locked pages
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table public.scan_sessions (
  id           uuid primary key,
  user_id      uuid not null default auth.uid() references auth.users(id) on delete cascade,
  status       text not null check (status in ('open','committed','discarded')),
  items        jsonb not null default '[]',
  receipt      jsonb,
  created_at   timestamptz not null default now(),
  committed_at timestamptz
);

create table public.portfolio_snapshots (
  user_id       uuid not null default auth.uid() references auth.users(id) on delete cascade,
  day           date not null,
  currency      char(3) not null,
  priced_minor  bigint not null,
  priced_lots   int not null,
  total_lots    int not null,
  cost_minor    bigint,
  primary key (user_id, day, currency)
);

create table public.card_notes (
  id          uuid primary key,
  user_id     uuid not null default auth.uid() references auth.users(id) on delete cascade,
  card_id     text not null,
  body        text not null,
  links       text[] not null default '{}',
  updated_at  timestamptz not null default now()
);

-- Cards anyone is collecting, without revealing who: lets price-sync prioritise them.
create function public.watched_card_ids() returns setof text
language sql stable security definer set search_path = public as $$
  select distinct card_id from public.holdings where deleted_at is null and not disposed
  union
  select distinct card_id from public.list_entries
$$;
revoke all on function public.watched_card_ids() from public;
grant execute on function public.watched_card_ids() to pa_ingest;

-- ───────────────────────── Row-level security ─────────────────────────

alter table public.catalog_series enable row level security;
alter table public.catalog_sets enable row level security;
alter table public.catalog_cards enable row level security;
alter table public.card_variants enable row level security;
alter table public.catalog_versions enable row level security;
alter table public.image_audit enable row level security;
alter table public.price_observations enable row level security;
alter table public.price_daily_snapshots enable row level security;
alter table public.sale_records enable row level security;
alter table public.fx_rates enable row level security;
alter table public.ingestion_runs enable row level security;
alter table public.job_locks enable row level security;
alter table public.sync_checkpoints enable row level security;
alter table public.catalog_stage enable row level security;
alter table public.source_health enable row level security;

-- Readers see physical, non-archived catalog rows only (digital Pocket rows stay server-side for audit).
create policy physical_read on public.catalog_series for select to anon, authenticated using (is_physical and archived_at is null);
create policy physical_read on public.catalog_sets   for select to anon, authenticated using (is_physical and archived_at is null);
create policy physical_read on public.catalog_cards  for select to anon, authenticated using (is_physical and archived_at is null);
create policy physical_read on public.card_variants  for select to anon, authenticated
  using (exists (select 1 from public.catalog_cards c where c.id = card_id and c.is_physical and c.archived_at is null));
create policy public_read on public.catalog_versions      for select to anon, authenticated using (true);
create policy public_read on public.price_observations    for select to anon, authenticated using (status = 'valid');
create policy public_read on public.price_daily_snapshots for select to anon, authenticated using (true);
create policy public_read on public.sale_records          for select to anon, authenticated using (true);
create policy public_read on public.fx_rates              for select to anon, authenticated using (true);
create policy public_read on public.source_health         for select to anon, authenticated using (true);
create policy public_read on public.ingestion_runs        for select to anon, authenticated using (true);  -- operational, no user data
-- image_audit, job_locks, sync_checkpoints, catalog_stage: no reader policies (operator data).

-- Ingestion role writes shared tables only.
do $$ declare t text; begin
  foreach t in array array['catalog_series','catalog_sets','catalog_cards','card_variants','catalog_versions',
    'image_audit','price_observations','price_daily_snapshots','sale_records','fx_rates','ingestion_runs',
    'job_locks','sync_checkpoints','catalog_stage','source_health'] loop
    execute format('create policy ingest_all on public.%I for all to pa_ingest using (true) with check (true)', t);
    execute format('grant select, insert, update, delete on public.%I to pa_ingest', t);
  end loop;
end $$;
grant usage on schema public to pa_ingest;
grant usage, select on all sequences in schema public to pa_ingest;
grant select on public.data_status to anon, authenticated, pa_ingest;
grant select on public.artist_index to anon, authenticated, pa_ingest;
-- pa_ingest must own the matview to refresh it.
alter materialized view public.artist_index owner to pa_ingest;

grant select on public.catalog_series, public.catalog_sets, public.catalog_cards, public.card_variants,
  public.catalog_versions, public.price_observations, public.price_daily_snapshots, public.sale_records,
  public.fx_rates, public.source_health to anon, authenticated;
grant select on public.ingestion_runs to anon, authenticated;

-- Private tables: owner-only, for every operation.
do $$ declare t text; begin
  foreach t in array array['profiles','holdings','lists','list_entries','binders','scan_sessions','portfolio_snapshots','card_notes'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('alter table public.%I force row level security', t);
    execute format('create policy owner_select on public.%I for select to authenticated using (user_id = auth.uid())', t);
    execute format('create policy owner_insert on public.%I for insert to authenticated with check (user_id = auth.uid())', t);
    execute format('create policy owner_update on public.%I for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid())', t);
    execute format('create policy owner_delete on public.%I for delete to authenticated using (user_id = auth.uid())', t);
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
    execute format('revoke all on public.%I from anon', t);
  end loop;
end $$;

-- A list entry may only point at the caller's own list.
create policy own_list_only on public.list_entries as restrictive for all to authenticated
  using (exists (select 1 from public.lists l where l.id = list_id and l.user_id = auth.uid()))
  with check (exists (select 1 from public.lists l where l.id = list_id and l.user_id = auth.uid()));

-- Create a profile row automatically for every new account.
create function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (user_id) values (new.id) on conflict do nothing;
  return new;
end $$;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- ───────────────────────── Storage (profile photos, private card photos) ─────────────────────────
-- Bucket "user-media" is private; objects live under "<user id>/...".
insert into storage.buckets (id, name, public) values ('user-media', 'user-media', false)
  on conflict (id) do nothing;

create policy user_media_select on storage.objects for select to authenticated
  using (bucket_id = 'user-media' and (storage.foldername(name))[1] = auth.uid()::text);
create policy user_media_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'user-media' and (storage.foldername(name))[1] = auth.uid()::text);
create policy user_media_update on storage.objects for update to authenticated
  using (bucket_id = 'user-media' and (storage.foldername(name))[1] = auth.uid()::text);
create policy user_media_delete on storage.objects for delete to authenticated
  using (bucket_id = 'user-media' and (storage.foldername(name))[1] = auth.uid()::text);
