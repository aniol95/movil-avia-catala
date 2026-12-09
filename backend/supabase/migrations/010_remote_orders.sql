-- ============================================================================
-- 010 — Remote orders from the family apps
--
-- 1. elder_commands: the family apps queue orders for the grandparent's phone
--    (hide, show or open an app, add or remove a home button, refresh the app
--    list). Every order carries an HMAC signature made with the pairing code
--    shown on the phone (Panel Técnico > Vincular app de la familia). The anon
--    key can insert rows, but the phone runs only orders whose signature
--    verifies, that are fresh (48 h) and that it has not run before. Signing
--    format and order kinds: docs/REMOTE_ORDERS.md.
-- 2. elder_apps: what the phone reports back: its launchable apps, the ones the
--    family allowed, the ones hidden and the custom home buttons (apps or web
--    links). The phone replaces its own rows; the family apps only read them.
-- 3. elder_command_guard: with the anon key an order can only move
--      pending -> running | cancelled      (phone claims, family cancels)
--      running -> done | failed | rejected (phone reports, with its result text)
--    and its signed columns never change. Other database roles are not limited.
--
-- Safe to run more than once.
-- ============================================================================

create table if not exists public.elder_commands (
    id uuid primary key default gen_random_uuid(),
    elder_id text not null references public.elders(id) on delete cascade,
    kind text not null check (kind in (
        'hide_app', 'show_app', 'open_app', 'add_button', 'remove_button', 'refresh_apps')),
    target text not null default '',
    label text not null default '',
    args text not null default '{}',
    issued_at bigint not null,
    sig text not null default '',
    status text not null default 'pending' check (status in (
        'pending', 'running', 'done', 'failed', 'rejected', 'cancelled')),
    result text not null default '',
    created_by text not null default '',
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);
create index if not exists elder_commands_elder_status
    on public.elder_commands (elder_id, status, created_at);
alter table public.elder_commands enable row level security;

drop trigger if exists elder_commands_touch_updated_at on public.elder_commands;
create trigger elder_commands_touch_updated_at
    before insert or update on public.elder_commands
    for each row execute function public.abuelo_touch_updated_at();

drop policy if exists pilot_commands_select on public.elder_commands;
create policy pilot_commands_select on public.elder_commands
    for select to anon, authenticated
    using (public.abuelo_is_pilot_elder(elder_id));

-- New orders always start as pending.
drop policy if exists pilot_commands_insert on public.elder_commands;
create policy pilot_commands_insert on public.elder_commands
    for insert to anon, authenticated
    with check (public.abuelo_is_pilot_elder(elder_id) and status = 'pending');

-- The phone claims (pending -> running) and reports (done/failed/rejected);
-- the family can cancel a pending one. Same key, so RLS cannot tell them apart:
-- the phone's own checks (signature, freshness, deny-list) are the real guard.
drop policy if exists pilot_commands_update on public.elder_commands;
create policy pilot_commands_update on public.elder_commands
    for update to anon, authenticated
    using (public.abuelo_is_pilot_elder(elder_id))
    with check (public.abuelo_is_pilot_elder(elder_id));

create table if not exists public.elder_apps (
    elder_id text not null references public.elders(id) on delete cascade,
    item_id text not null,                 -- package name, or 'web:<uuid>' for a web button
    kind text not null default 'app' check (kind in ('app', 'web')),
    label text not null default '',
    package_name text not null default '',
    url text not null default '',
    version_name text not null default '',
    is_system boolean not null default false,
    hidden boolean not null default false,
    approved boolean not null default false, -- the family allowed it: the kiosk may open it
    on_home boolean not null default false,
    button_label text not null default '',
    icon_png text not null default '',     -- base64 PNG, 96 px, optional
    updated_at timestamptz not null default now(),
    primary key (elder_id, item_id)
);
alter table public.elder_apps enable row level security;

drop trigger if exists elder_apps_touch_updated_at on public.elder_apps;
create trigger elder_apps_touch_updated_at
    before insert or update on public.elder_apps
    for each row execute function public.abuelo_touch_updated_at();

drop policy if exists pilot_apps_select on public.elder_apps;
create policy pilot_apps_select on public.elder_apps
    for select to anon, authenticated
    using (public.abuelo_is_pilot_elder(elder_id));

drop policy if exists pilot_apps_insert on public.elder_apps;
create policy pilot_apps_insert on public.elder_apps
    for insert to anon, authenticated
    with check (public.abuelo_is_pilot_elder(elder_id));

drop policy if exists pilot_apps_update on public.elder_apps;
create policy pilot_apps_update on public.elder_apps
    for update to anon, authenticated
    using (public.abuelo_is_pilot_elder(elder_id))
    with check (public.abuelo_is_pilot_elder(elder_id));

drop policy if exists pilot_apps_delete on public.elder_apps;
create policy pilot_apps_delete on public.elder_apps
    for delete to anon, authenticated
    using (public.abuelo_is_pilot_elder(elder_id));

grant select, insert, update on public.elder_commands to anon, authenticated;
grant select, insert, update, delete on public.elder_apps to anon, authenticated;

create or replace function public.elder_command_guard()
returns trigger
language plpgsql
as $$
begin
    if current_user not in ('anon', 'authenticated') then
        return new;
    end if;
    if (new.id, new.elder_id, new.kind, new.target, new.label, new.args, new.issued_at,
        new.sig, new.created_by, new.created_at)
       is distinct from
       (old.id, old.elder_id, old.kind, old.target, old.label, old.args, old.issued_at,
        old.sig, old.created_by, old.created_at) then
        raise exception 'signed order fields cannot change' using errcode = '42501';
    end if;
    if new.status = old.status and new.result is not distinct from old.result then
        return new;  -- no-op update
    end if;
    if (old.status = 'pending' and new.status in ('running', 'cancelled'))
       or (old.status = 'running' and new.status in ('done', 'failed', 'rejected')) then
        return new;
    end if;
    raise exception 'order status cannot go from % to %', old.status, new.status
        using errcode = '42501';
end;
$$;

drop trigger if exists elder_commands_guard on public.elder_commands;
create trigger elder_commands_guard
    before update on public.elder_commands
    for each row execute function public.elder_command_guard();
