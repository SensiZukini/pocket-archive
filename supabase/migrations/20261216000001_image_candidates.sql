-- CardCorpus as an identity-checked image source, a review state, and the evidence behind every non-TCGdex image.
-- Additive only: no holding, list, binder, note, profile or acquisition row is touched.

alter table public.catalog_cards drop constraint if exists catalog_cards_image_source_check;
alter table public.catalog_cards add constraint catalog_cards_image_source_check
  check (image_source in ('tcgdex', 'tcgdex-cdn', 'pokemontcg-data', 'manual', 'cardcorpus'));

alter table public.image_registry drop constraint if exists image_registry_state_check;
alter table public.image_registry add constraint image_registry_state_check
  check (state in ('ok', 'unresolved', 'suspect', 'review'));
alter table public.image_registry drop constraint if exists image_registry_source_check;
alter table public.image_registry add constraint image_registry_source_check
  check (source in ('tcgdex', 'tcgdex-cdn', 'pokemontcg', 'manual', 'cardcorpus'));

alter table public.image_registry
  add column if not exists bucket           text,   -- coverage dashboard state (exact_verified, awaiting_identity_review, ...)
  add column if not exists evidence         jsonb,  -- source record, printed number/name, rule, conflicts
  add column if not exists source_page      text,   -- human page for the source record
  add column if not exists permission_basis text,   -- why the app may show this image
  add column if not exists next_action      text;   -- what would resolve or confirm it
create index if not exists image_registry_bucket on public.image_registry (lang, bucket);
