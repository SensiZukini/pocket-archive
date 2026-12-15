-- Lists and binders need enough card facts to render offline on a new device.
alter table public.list_entries add column if not exists card_ref jsonb;
alter table public.card_notes add column if not exists deleted_at timestamptz;
create unique index if not exists card_notes_user_card on public.card_notes (user_id, card_id);
