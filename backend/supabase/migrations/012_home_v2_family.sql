-- ============================================================================
-- 012 — Family settings for the new home screen (UI v2)
--
-- 1. elders.tile_order        Order of the home buttons chosen by the family, as tile keys:
--                             phone, whatsapp, photos, ask (PREGUNTAR), radio, camera, lupa,
--                             bank, sos (URGENCIA), custom:<item_id> (a family button of
--                             elder_apps). Empty = the phone's default order. The phone skips
--                             keys it does not know and adds the buttons the list leaves out
--                             after the listed ones.
-- 2. elders.show_sos_tile     URGENCIA on page 2 (off by default; never a filler button).
--    elders.urgent_contact_id Who URGENCIA calls. Null = face 1. Must be a contact of the same
--                             elder; deleting the contact clears it.
-- 3. elder_contacts.avatar_index  Colour of the initials circle, 0-4 (avatar_1 … avatar_5 on the
--                             phone), never an ARGB value. Null = by position, as before. Rows that
--                             have none get their position's colour once.
-- 4. elders.whatsapp_photo_chats  Names of the WhatsApp chats whose pictures may appear in her
--                             FOTOS album. Empty = none (the default).
-- 5. elders.is_demo           A profile made for demonstrations and recordings (made-up people,
--                             no real data). The family apps can show only these, or hide them.
-- 6. elder_expired_notices    Missed calls and messages that already left her screens (they
--                             expire after 12-48 h, or 2 h after she opened them). The phone
--                             uploads them; the family apps list the last 7 days, so a message
--                             from a clinic she does not know is not lost. Rows older than 7 days
--                             are deleted on every upload and never returned. At most 60 per
--                             elder. Only who and when: never the text of a message (anyone
--                             with the family key can read these rows, and texts carry bank
--                             codes and medical appointments).
--
-- Same trust model as 002: the anon key ships inside the apps and works like a family
-- password; it reaches only the elders of the family in 002.
--
-- Safe to run more than once.
-- ============================================================================

-- 1. Tile order ---------------------------------------------------------------
alter table public.elders add column if not exists tile_order text[] not null default '{}';

-- Shape only, so a later phone can add buttons without a new migration: at most 24 keys,
-- no repeats, each a short lowercase word or custom:<item_id>.
create or replace function public.tile_order_ok(p_keys text[])
returns boolean
language sql
immutable
as $$
    select p_keys is not null
       and coalesce(cardinality(p_keys), 0) <= 24
       and coalesce(array_position(p_keys, null), 0) = 0
       and (select count(*) = count(distinct k)
                   and bool_and(k ~ '^([a-z][a-z0-9_]{0,23}|custom:[A-Za-z0-9._:-]{1,160})$')
            from unnest(p_keys) as k)
           is not false;
$$;

alter table public.elders drop constraint if exists elders_tile_order_ok;
alter table public.elders add constraint elders_tile_order_ok check (public.tile_order_ok(tile_order));

-- 2. URGENCIA ------------------------------------------------------------------
alter table public.elders add column if not exists show_sos_tile boolean not null default false;
alter table public.elders add column if not exists urgent_contact_id uuid;

alter table public.elders drop constraint if exists elders_urgent_contact_fk;
alter table public.elders add constraint elders_urgent_contact_fk
    foreign key (urgent_contact_id) references public.elder_contacts(id) on delete set null;

-- The urgent contact must be one of her own contacts.
create or replace function public.elders_urgent_contact_check()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
    if new.urgent_contact_id is not null and not exists (
        select 1 from public.elder_contacts c
        where c.id = new.urgent_contact_id and c.elder_id = new.id) then
        raise exception 'urgent contact belongs to another elder' using errcode = '23503';
    end if;
    return new;
end;
$$;
revoke all on function public.elders_urgent_contact_check() from public;

drop trigger if exists elders_urgent_contact_check on public.elders;
create trigger elders_urgent_contact_check
    before insert or update of urgent_contact_id on public.elders
    for each row execute function public.elders_urgent_contact_check();

-- A contact that moves to another elder stops being the first one's urgent contact.
create or replace function public.elder_contacts_urgent_follow()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
    if new.elder_id is distinct from old.elder_id then
        update public.elders set urgent_contact_id = null
        where id = old.elder_id and urgent_contact_id = old.id;
    end if;
    return new;
end;
$$;
revoke all on function public.elder_contacts_urgent_follow() from public;

drop trigger if exists elder_contacts_urgent_follow on public.elder_contacts;
create trigger elder_contacts_urgent_follow
    after update of elder_id on public.elder_contacts
    for each row execute function public.elder_contacts_urgent_follow();

-- 3. Avatar colour ---------------------------------------------------------------
alter table public.elder_contacts add column if not exists avatar_index smallint;
alter table public.elder_contacts drop constraint if exists elder_contacts_avatar_index_ok;
alter table public.elder_contacts add constraint elder_contacts_avatar_index_ok
    check (avatar_index is null or avatar_index between 0 and 4);

-- The colour each contact has today (its position in her list, as the phone picks it), kept
-- from now on. Only rows without one, so a second run changes nothing.
with ranked as (
    select id, ((row_number() over (partition by elder_id order by sort_order, created_at, id) - 1) % 5)::smallint as idx
    from public.elder_contacts
)
update public.elder_contacts c set avatar_index = r.idx
from ranked r
where c.id = r.id and c.avatar_index is null;

-- 4. WhatsApp chats for her album ------------------------------------------------
alter table public.elders add column if not exists whatsapp_photo_chats text[] not null default '{}';

create or replace function public.whatsapp_photo_chats_ok(p_chats text[])
returns boolean
language sql
immutable
as $$
    select p_chats is not null
       and coalesce(cardinality(p_chats), 0) <= 10
       and coalesce(array_position(p_chats, null), 0) = 0
       and (select bool_and(char_length(btrim(n)) between 1 and 40 and n !~ '[[:cntrl:]]')
            from unnest(p_chats) as n)
           is not false;
$$;

alter table public.elders drop constraint if exists elders_whatsapp_photo_chats_ok;
alter table public.elders add constraint elders_whatsapp_photo_chats_ok
    check (public.whatsapp_photo_chats_ok(whatsapp_photo_chats));

-- 5. Demo profile ------------------------------------------------------------------
alter table public.elders add column if not exists is_demo boolean not null default false;
-- The made-up grandmother used for recordings on the development stack (no-op elsewhere).
update public.elders set is_demo = true where id = 'carmen_demo' and not is_demo;

-- 6. Expired notices (last 7 days) --------------------------------------------------
create table if not exists public.elder_expired_notices (
    elder_id text not null references public.elders(id) on delete cascade,
    id text not null check (id ~ '^[A-Za-z0-9:._-]{1,80}$'),  -- the phone's notice id
    kind text not null check (kind in ('call', 'sms')),
    sender text not null default '' check (char_length(sender) <= 60),  -- a contact's name as her
                                                 -- phone shows it, else 'número desconocido'
    phone text not null default '' check (char_length(phone) <= 32),  -- a contact's number only
    body text not null default '',               -- always '' (see the scrub below); kept so a
                                                 -- phone that still sends "body" is not refused
    known boolean not null default false,        -- the sender is one of her contacts
    call_count int not null default 1 check (call_count between 1 and 99),
    happened_at timestamptz not null,
    seen_at timestamptz,                         -- when she opened it on her phone
    expired_at timestamptz not null,
    uploaded_at timestamptz not null default now(),
    primary key (elder_id, id)
);
create index if not exists elder_expired_notices_elder_expired
    on public.elder_expired_notices (elder_id, expired_at desc);
alter table public.elder_expired_notices enable row level security;

-- Before a row is stored:
-- * A row that expired more than 7 days ago is skipped, not refused: the phone sends all its
--   pending notices in one request, and one row refused by the rules below would refuse them all.
-- * Times ahead of the cloud's clock (a phone clock running fast) become the cloud's now, for
--   the same reason.
-- * The text of a message is never stored, whatever the phone sends: anyone with the family key
--   can read these rows, and texts carry bank codes and medical appointments. Who and when only.
-- * Someone who is not in her contacts is only 'número desconocido', never their number or the
--   sender name an SMS came with (privacy text approved 2026-12-09). Her phone already sends it
--   so; this is the backstop for older phones.
create or replace function public.elder_expired_notices_scrub()
returns trigger
language plpgsql
as $$
begin
    if new.expired_at < now() - interval '7 days' then
        return null;
    end if;
    new.expired_at := least(new.expired_at, now());
    new.happened_at := least(new.happened_at, new.expired_at);
    if new.seen_at is not null then
        new.seen_at := least(new.seen_at, new.expired_at);
    end if;
    new.body := '';
    if not new.known then
        new.sender := 'número desconocido';
        new.phone := '';
    end if;
    new.uploaded_at := now();
    return new;
end;
$$;

drop trigger if exists elder_expired_notices_scrub on public.elder_expired_notices;
create trigger elder_expired_notices_scrub
    before insert or update on public.elder_expired_notices
    for each row execute function public.elder_expired_notices_scrub();

-- Clouds that ran an earlier 012 kept message texts and strangers' numbers: drop rows past 7
-- days (the scrub would skip those), blank the rest, then forbid both for good. One statement,
-- so it is atomic and now() is the same throughout, whether or not the runner wraps this file in
-- a transaction (a row crossing the 7-day line between steps would otherwise fail the checks).
do $$
begin
    delete from public.elder_expired_notices where expired_at < now() - interval '7 days';
    update public.elder_expired_notices set body = '' where body <> '';
    update public.elder_expired_notices set sender = 'número desconocido', phone = ''
        where not known and (sender <> 'número desconocido' or phone <> '');
    alter table public.elder_expired_notices drop column if exists body_hidden;
    alter table public.elder_expired_notices drop constraint if exists elder_expired_notices_body_check;
    alter table public.elder_expired_notices drop constraint if exists elder_expired_notices_no_body;
    alter table public.elder_expired_notices add constraint elder_expired_notices_no_body check (body = '');
    alter table public.elder_expired_notices drop constraint if exists elder_expired_notices_unknown_hidden;
    alter table public.elder_expired_notices add constraint elder_expired_notices_unknown_hidden
        check (known or (sender = 'número desconocido' and phone = ''));
end;
$$;

-- Every upload drops rows that expired more than 7 days ago and keeps the newest 60 per elder.
create or replace function public.elder_expired_notices_prune()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
    delete from public.elder_expired_notices where expired_at < now() - interval '7 days';
    delete from public.elder_expired_notices n
    using (select elder_id, id,
                  row_number() over (partition by elder_id order by expired_at desc, id) as rn
           from public.elder_expired_notices) r
    where n.elder_id = r.elder_id and n.id = r.id and r.rn > 60;
    return null;
end;
$$;
revoke all on function public.elder_expired_notices_prune() from public;

drop trigger if exists elder_expired_notices_prune on public.elder_expired_notices;
create trigger elder_expired_notices_prune
    after insert or update on public.elder_expired_notices
    for each statement execute function public.elder_expired_notices_prune();

-- The family apps read and may remove rows; the phone adds and updates them
-- (POST elder_expired_notices?on_conflict=elder_id,id with resolution=merge-duplicates).
-- Rows older than 7 days are never returned, even before the next upload prunes them.
drop policy if exists pilot_expired_notices_select on public.elder_expired_notices;
create policy pilot_expired_notices_select on public.elder_expired_notices
    for select to anon, authenticated
    using (public.abuelo_is_pilot_elder(elder_id) and expired_at >= now() - interval '7 days');

drop policy if exists pilot_expired_notices_insert on public.elder_expired_notices;
create policy pilot_expired_notices_insert on public.elder_expired_notices
    for insert to anon, authenticated
    with check (public.abuelo_is_pilot_elder(elder_id)
                and expired_at >= now() - interval '7 days'
                and expired_at <= now() + interval '10 minutes'
                and happened_at <= expired_at);

drop policy if exists pilot_expired_notices_update on public.elder_expired_notices;
create policy pilot_expired_notices_update on public.elder_expired_notices
    for update to anon, authenticated
    using (public.abuelo_is_pilot_elder(elder_id))
    with check (public.abuelo_is_pilot_elder(elder_id)
                and expired_at >= now() - interval '7 days'
                and expired_at <= now() + interval '10 minutes'
                and happened_at <= expired_at);

drop policy if exists pilot_expired_notices_delete on public.elder_expired_notices;
create policy pilot_expired_notices_delete on public.elder_expired_notices
    for delete to anon, authenticated
    using (public.abuelo_is_pilot_elder(elder_id));

revoke all on public.elder_expired_notices from anon, authenticated;
grant select, insert, update, delete on public.elder_expired_notices to anon, authenticated;

-- PostgREST picks up the new columns and table without a restart.
notify pgrst, 'reload schema';
