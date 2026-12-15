-- Persistent card-image manifest (written by `python -m pa_sync image-repair`).
-- One row per catalog printing. Records where the image came from, what was validated and when,
-- whether it shows the exact printing or a shared base image, and any unresolved issue.
-- Additive only: no existing table, holding, list, binder or note is touched.

alter table public.catalog_cards drop constraint if exists catalog_cards_image_source_check;
alter table public.catalog_cards add constraint catalog_cards_image_source_check
  check (image_source in ('tcgdex', 'tcgdex-cdn', 'pokemontcg-data', 'manual'));

create table if not exists public.image_registry (
  card_id          text primary key,                       -- "en/base1-4" (catalog_cards.id)
  lang             text not null check (lang in ('en','ja')),
  state            text not null check (state in ('ok','unresolved','suspect')),
  source           text check (source in ('tcgdex','tcgdex-cdn','pokemontcg','manual')),
  source_record_id text,
  original_url     text,                                   -- TCGdex base (quality/format added by the client) or full URL
  durable_url      text,                                   -- mirrored copy, only where the source permits it (none today)
  ext              text,
  has_high         boolean not null default true,
  width            int,
  height           int,
  mime             text,
  bytes            int,
  sha256           text,
  dhash            text,
  match            text check (match in ('exact_printing','base_reference')),
  issue            text,
  detail           text,
  repair_category  text,                                   -- A requested incorrectly, B wrong card, C missing source, D rendering/cache
  checked_at       timestamptz,
  updated_at       timestamptz not null default now()
);
create index if not exists image_registry_state on public.image_registry (lang, state);
create index if not exists image_registry_sha on public.image_registry (sha256) where sha256 is not null;

alter table public.image_registry enable row level security;
-- Catalog-level, non-personal metadata: readable by app clients, written only by the ingestion role.
create policy public_read on public.image_registry for select to anon, authenticated using (true);
create policy ingest_all on public.image_registry for all to pa_ingest using (true) with check (true);
grant select on public.image_registry to anon, authenticated;
grant select, insert, update, delete on public.image_registry to pa_ingest;
