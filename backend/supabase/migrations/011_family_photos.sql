-- ============================================================================
-- 011 — Family photos
--
-- 1. Storage bucket family-photos: not public, JPEG only, at most 1 MiB a file.
--    Object paths:  <elder_id>/contacts/<uuid>.jpg   a contact's face
--                   <elder_id>/reminders/<uuid>.jpg  a medicine box
--                   <elder_id>/album/<uuid>.jpg      a photo for her FOTOS album
--    Every photo gets a new lowercase uuid, so a file is never overwritten and a new
--    path always means a new picture. There is no update policy: no overwrite, no move.
-- 2. elder_contacts.photo_url and elder_reminders.pillbox_photo_url (001) hold the
--    object path of the face or box photo (a path, never a URL), or null. A check
--    keeps each one inside the folder of its own elder. Values that do not fit are
--    cleared first (no app ever wrote these columns before this file).
-- 3. elder_photos: one row per album photo: who sent it (at most 10 characters, shown
--    on her phone as "Te la mandó <name>") and when (written by the database). A row
--    is accepted only once its file is in the bucket. At most 60 rows per elder.
--    Rows are never edited.
-- 4. Storage policies: the anon key reads, adds and deletes files only in the folder
--    of an elder of the family in 002, only with the paths above, and at most 60 face,
--    40 box and 80 album files per elder.
-- 5. A guard trigger on storage.objects repeats the path, family and cap checks for
--    every role and every upload route, and also refuses compressed files
--    (Content-Encoding), types other than JPEG, more than 256 bytes of user metadata,
--    and any rename, move or overwrite. Storage checks the policies only when a signed
--    upload URL is created and then writes the file as its own admin role, so the
--    policies alone do not bind signed uploads.
--
-- Same trust model as 002: the anon key ships inside the apps and works like a family
-- password; anyone holding it can see, add and remove this family's photos, and can
-- create signed download links that work without the key until the file is deleted or
-- the project's JWT secret is rotated (the apps never create them).
-- Files are removed through the Storage API, never with SQL (storage refuses direct
-- deletes); the family apps remove files that no row points to.
-- The helper functions count files in storage.objects as the role that runs this file,
-- so it must run as a role that bypasses row level security (postgres, as in the SQL
-- Editor or the Supabase CLI) and may create triggers on storage.objects. It stops with
-- an error, before changing anything, otherwise.
--
-- Safe to run more than once.
-- ============================================================================

do $$
begin
    if not exists (select 1 from pg_roles
                   where rolname = current_user and (rolbypassrls or rolsuper)) then
        raise exception '011 must run as a role that bypasses row level security (postgres)'
            using errcode = '42501';
    end if;
    if not has_table_privilege(current_user, 'storage.objects', 'TRIGGER') then
        raise exception '011 needs the TRIGGER privilege on storage.objects for its guard trigger'
            using errcode = '42501';
    end if;
end
$$;

-- 1. Bucket -------------------------------------------------------------------
-- Only the columns every storage version has, so the hosted project accepts it too.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('family-photos', 'family-photos', false, 1048576, array['image/jpeg'])
on conflict (id) do update
    set public = excluded.public,
        file_size_limit = excluded.file_size_limit,
        allowed_mime_types = excluded.allowed_mime_types;

-- 2. Face and box photo paths ------------------------------------------------
comment on column public.elder_contacts.photo_url is
    'Face photo: object path <elder_id>/contacts/<uuid>.jpg in the family-photos bucket, or null';
comment on column public.elder_reminders.pillbox_photo_url is
    'Medicine box photo: object path <elder_id>/reminders/<uuid>.jpg in the family-photos bucket, or null';

-- The checks use only built-in functions, so every role that writes these tables keeps working.
update public.elder_contacts set photo_url = null
where photo_url is not null and photo_url <> ''
  and not (photo_url ~ '^[A-Za-z0-9_-]{1,64}/contacts/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
           and split_part(photo_url, '/', 1) = elder_id);
update public.elder_reminders set pillbox_photo_url = null
where pillbox_photo_url is not null and pillbox_photo_url <> ''
  and not (pillbox_photo_url ~ '^[A-Za-z0-9_-]{1,64}/reminders/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
           and split_part(pillbox_photo_url, '/', 1) = elder_id);

alter table public.elder_contacts drop constraint if exists elder_contacts_photo_path;
alter table public.elder_contacts add constraint elder_contacts_photo_path check (
    photo_url is null or photo_url = ''
    or (photo_url ~ '^[A-Za-z0-9_-]{1,64}/contacts/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
        and split_part(photo_url, '/', 1) = elder_id));

alter table public.elder_reminders drop constraint if exists elder_reminders_box_photo_path;
alter table public.elder_reminders add constraint elder_reminders_box_photo_path check (
    pillbox_photo_url is null or pillbox_photo_url = ''
    or (pillbox_photo_url ~ '^[A-Za-z0-9_-]{1,64}/reminders/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
        and split_part(pillbox_photo_url, '/', 1) = elder_id));

-- 3. Album rows ----------------------------------------------------------------
-- id is the uuid of the file, so a retried insert is the same row; object_path is
-- derived from it and cannot point anywhere else.
create table if not exists public.elder_photos (
    id uuid primary key,
    elder_id text not null references public.elders(id) on delete cascade,
    sender_name text not null default '',
    created_at timestamptz not null default now(),
    object_path text generated always as (elder_id || '/album/' || id::text || '.jpg') stored
);
-- The sender check is (re)built here so a second run upgrades it. Control, format,
-- bidi, invisible and tag characters are written as \u escapes (ASCII only, safe to
-- paste); letters of every script stay allowed. Names that no longer pass are emptied
-- first, which shows as «Te la mandó tu familia».
update public.elder_photos set sender_name = ''
where char_length(sender_name) > 10
   or sender_name ~ '[[:cntrl:]\u00AD\u034F\u061C\u115F\u1160\u17B4\u17B5\u180E\u200B-\u200F\u2028\u2029\u202A-\u202E\u2060-\u206F\u2800\u3164\uFEFF\uFFA0\uFFF9-\uFFFB\U000E0000-\U000E007F]';
alter table public.elder_photos drop constraint if exists elder_photos_sender_ok;
alter table public.elder_photos add constraint elder_photos_sender_ok check (
    char_length(sender_name) <= 10
    and sender_name !~ '[[:cntrl:]\u00AD\u034F\u061C\u115F\u1160\u17B4\u17B5\u180E\u200B-\u200F\u2028\u2029\u202A-\u202E\u2060-\u206F\u2800\u3164\uFEFF\uFFA0\uFFF9-\uFFFB\U000E0000-\U000E007F]');
create index if not exists elder_photos_elder_created on public.elder_photos (elder_id, created_at desc);
alter table public.elder_photos enable row level security;

-- 4. Helpers -------------------------------------------------------------------
-- Each one checks the family of 002 itself, so the anon key cannot use them to learn
-- anything about other families.

-- True when p_name is already in the bucket and belongs to an elder of the family in 002.
create or replace function public.family_photo_exists(p_name text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
    select public.abuelo_is_pilot_elder(split_part(p_name, '/', 1))
       and exists (select 1 from storage.objects o
                   where o.bucket_id = 'family-photos' and o.name = p_name);
$$;

-- True when an elder of the family in 002 may add p_name: the file is already there (a
-- retried upload then gets "already exists" instead of a refusal) or its folder holds
-- fewer files than its limit: 60 faces, 40 boxes, 80 album photos.
create or replace function public.family_photo_room(p_name text)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
    v_elder text := split_part(p_name, '/', 1);
    v_kind text := split_part(p_name, '/', 2);
    v_prefix text := split_part(p_name, '/', 1) || '/' || split_part(p_name, '/', 2) || '/';
    v_limit int := case split_part(p_name, '/', 2)
                       when 'contacts' then 60 when 'reminders' then 40 when 'album' then 80 else 0 end;
begin
    if p_name is null or not public.abuelo_is_pilot_elder(v_elder) then
        return false;
    end if;
    if exists (select 1 from storage.objects o
               where o.bucket_id = 'family-photos' and o.name = p_name) then
        return true;
    end if;
    return (select count(*) from storage.objects o
            where o.bucket_id = 'family-photos'
              and left(o.name, length(v_prefix)) = v_prefix) < v_limit;
end;
$$;

-- True when an elder of the family in 002 may add album row p_id: the row is already
-- there (a retry) or the elder has fewer than 60 album photos. VOLATILE and locked per
-- elder, so it sees the rows added earlier in the same statement (a bulk insert) and
-- rows committed by a parallel insert that held the lock first.
create or replace function public.elder_photos_room(p_elder_id text, p_id uuid)
returns boolean
language plpgsql
volatile
security definer
set search_path = public
as $$
begin
    if p_elder_id is null or not public.abuelo_is_pilot_elder(p_elder_id) then
        return false;
    end if;
    perform pg_advisory_xact_lock(hashtext('elder_photos:' || p_elder_id));
    return exists (select 1 from public.elder_photos where id = p_id and elder_id = p_elder_id)
        or (select count(*) from public.elder_photos where elder_id = p_elder_id) < 60;
end;
$$;

revoke all on function public.family_photo_exists(text) from public;
grant execute on function public.family_photo_exists(text) to anon, authenticated;
revoke all on function public.family_photo_room(text) from public;
grant execute on function public.family_photo_room(text) to anon, authenticated;
revoke all on function public.elder_photos_room(text, uuid) from public;
grant execute on function public.elder_photos_room(text, uuid) to anon, authenticated;

-- 5. Album row policies --------------------------------------------------------
drop policy if exists pilot_photos_select on public.elder_photos;
create policy pilot_photos_select on public.elder_photos
    for select to anon, authenticated
    using (public.abuelo_is_pilot_elder(elder_id));

-- Upload the file first, then add its row.
drop policy if exists pilot_photos_insert on public.elder_photos;
create policy pilot_photos_insert on public.elder_photos
    for insert to anon, authenticated
    with check (public.elder_photos_room(elder_id, id)
                and public.family_photo_exists(elder_id || '/album/' || id::text || '.jpg'));

drop policy if exists pilot_photos_delete on public.elder_photos;
create policy pilot_photos_delete on public.elder_photos
    for delete to anon, authenticated
    using (public.abuelo_is_pilot_elder(elder_id));

-- 6. File policies (storage.objects) -------------------------------------------
-- The policy names on storage.objects are shared by every bucket, hence family_photos_*.
drop policy if exists family_photos_select on storage.objects;
create policy family_photos_select on storage.objects
    for select to anon, authenticated
    using (bucket_id = 'family-photos'
           and public.abuelo_is_pilot_elder(split_part(name, '/', 1)));

drop policy if exists family_photos_insert on storage.objects;
create policy family_photos_insert on storage.objects
    for insert to anon, authenticated
    with check (bucket_id = 'family-photos'
                and name ~ '^[A-Za-z0-9_-]{1,64}/(contacts|reminders|album)/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
                and public.family_photo_room(name));

-- The Storage API needs select and delete to remove a file.
drop policy if exists family_photos_delete on storage.objects;
create policy family_photos_delete on storage.objects
    for delete to anon, authenticated
    using (bucket_id = 'family-photos'
           and public.abuelo_is_pilot_elder(split_part(name, '/', 1)));

-- 7. File guard (every role, every upload route) -----------------------------
-- Storage checks the policies above only when a signed upload URL is created; the
-- upload itself is then written by storage's own admin role, which skips them. This
-- trigger runs for every role, so signed uploads, TUS, S3 multipart and copy obey the
-- same rules. Its refusal carries the policy message, so the apps read it as REFUSED.
-- A file that is already there skips the cap (a retry then gets "already exists").
-- Only INSERT is checked in full: on UPDATE it refuses a rename, a move or new bytes,
-- and lets storage's own bookkeeping through, also for elders no longer in the family.
create or replace function public.family_photos_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
    v_kind text;
    v_prefix text;
    v_limit int;
begin
    if tg_op = 'UPDATE' then
        if (old.bucket_id = 'family-photos' or new.bucket_id = 'family-photos')
           and (new.bucket_id is distinct from old.bucket_id
                or new.name is distinct from old.name
                or new.version is distinct from old.version) then
            raise exception 'new row violates row-level security policy (family-photos files are write-once)'
                using errcode = '42501';
        end if;
        return new;
    end if;

    if new.bucket_id is distinct from 'family-photos' then
        return new;
    end if;
    if new.name is null
       or new.name !~ '^[A-Za-z0-9_-]{1,64}/(contacts|reminders|album)/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
       or not public.abuelo_is_pilot_elder(split_part(new.name, '/', 1))
       or coalesce(new.metadata->>'contentEncoding', '') not in ('', 'identity')
       or coalesce(lower(btrim(split_part(new.metadata->>'mimetype', ';', 1))), 'image/jpeg') <> 'image/jpeg'
       or (new.user_metadata is not null and octet_length(new.user_metadata::text) > 256) then
        raise exception 'new row violates row-level security policy (family-photos guard)'
            using errcode = '42501';
    end if;

    v_kind := split_part(new.name, '/', 2);
    v_prefix := split_part(new.name, '/', 1) || '/' || v_kind || '/';
    v_limit := case v_kind when 'contacts' then 60 when 'reminders' then 40 else 80 end;
    -- One writer per folder at a time, so parallel uploads cannot pass the cap together.
    perform pg_advisory_xact_lock(hashtext('family-photos:' || v_prefix));
    if not exists (select 1 from storage.objects o
                   where o.bucket_id = 'family-photos' and o.name = new.name)
       and (select count(*) from storage.objects o
            where o.bucket_id = 'family-photos'
              and left(o.name, length(v_prefix)) = v_prefix) >= v_limit then
        raise exception 'new row violates row-level security policy (family-photos folder full)'
            using errcode = '42501';
    end if;
    return new;
end;
$$;
revoke all on function public.family_photos_guard() from public;

create or replace trigger family_photos_guard
    before insert or update on storage.objects
    for each row execute function public.family_photos_guard();

-- 8. Grants --------------------------------------------------------------------
-- Rows are written once: who sent it and when stay as written, and created_at is
-- always the server's time (it orders and dates the photos on her phone).
revoke all on public.elder_photos from anon, authenticated;
grant select, delete on public.elder_photos to anon, authenticated;
grant insert (id, elder_id, sender_name) on public.elder_photos to anon, authenticated;
