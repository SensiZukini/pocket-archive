-- Wishlist targets: exact printing (card + variant_key, existing column) or artwork, plus language,
-- minimum condition, fulfilment state and history. Owner-only like the rest of list_entries (existing RLS).
alter table public.list_entries add column if not exists target jsonb;
comment on column public.list_entries.target is
  'Wishlist target details: {kind, artworkId, languages, conditionMin, fulfilledQty, state, history}. Private, owner-only.';
