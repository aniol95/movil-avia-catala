-- ============================================================================
-- Home v2 family settings: rules test for 012 (run after 012_home_v2_family.sql)
--
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f backend/supabase/tests/home_v2_family_check.sql
--
-- Everything runs inside one transaction that is rolled back at the end, so it
-- leaves no row or elder behind. It creates its own elders: casa_prueba and
-- casa_vecina in the family of 002, and casa_otra in a family of its own. The
-- cases run as the anon role. Each case is a DO block that raises 'Tn failed' on
-- a wrong outcome; expected refusals are caught. Prints HOME V2 RULES OK.
-- ============================================================================

\set ON_ERROR_STOP 1
begin;

-- Setup (as the owner) ------------------------------------------------------
insert into public.families (id, name)
values ('00000000-0000-0000-0000-0000000000f8', 'Casa otra familia');
insert into public.elders (id, family_id, name) values
    ('casa_prueba', '00000000-0000-0000-0000-000000000001', 'Prueba'),
    ('casa_vecina', '00000000-0000-0000-0000-000000000001', 'Vecina'),
    ('casa_otra',   '00000000-0000-0000-0000-0000000000f8', 'Otra');
insert into public.elder_contacts (id, elder_id, name, phone, sort_order) values
    ('aaaaaaaa-0000-4000-8000-000000000001', 'casa_prueba', 'Paco', '+34600000001', 0),
    ('aaaaaaaa-0000-4000-8000-000000000002', 'casa_prueba', 'Pilar', '+34600000002', 1),
    ('aaaaaaaa-0000-4000-8000-000000000003', 'casa_vecina', 'Manolo', '+34600000003', 0);
-- An old row (8 days) that anon must not see and the next upload must prune.
insert into public.elder_expired_notices (elder_id, id, kind, sender, happened_at, expired_at)
values ('casa_prueba', 'old-1', 'call', 'Paco', now() - interval '9 days', now() - interval '8 days');
-- A row of the other family.
insert into public.elder_expired_notices (elder_id, id, kind, sender, happened_at, expired_at)
values ('casa_otra', 'otra-1', 'sms', 'Otra', now() - interval '1 day', now() - interval '1 hour');

set local role anon;

-- T1 a valid tile order (PREGUNTAR is "ask"; family buttons are custom:<item_id>)
do $$
begin
    update public.elders set tile_order = array['phone','whatsapp','photos','ask','radio','camera','lupa','bank','sos','custom:web:1b2c']
    where id = 'casa_prueba';
    if not found then raise exception 'T1 failed: tile order not saved'; end if;
end
$$;

-- T2 a key twice [check]
do $$
begin
    update public.elders set tile_order = array['phone','phone'] where id = 'casa_prueba';
    raise exception 'T2 failed: repeated key accepted';
exception when check_violation then null;
end
$$;

-- T3 a key that is not a key [check]
do $$
begin
    update public.elders set tile_order = array['Phone; drop'] where id = 'casa_prueba';
    raise exception 'T3 failed: bad key accepted';
exception when check_violation then null;
end
$$;

-- T4 more than 24 keys [check]
do $$
begin
    update public.elders set tile_order = (select array_agg('k' || g) from generate_series(1, 25) g)
    where id = 'casa_prueba';
    raise exception 'T4 failed: 25 keys accepted';
exception when check_violation then null;
end
$$;

-- T5 URGENCIA on, calling her second contact
do $$
begin
    update public.elders set show_sos_tile = true, urgent_contact_id = 'aaaaaaaa-0000-4000-8000-000000000002'
    where id = 'casa_prueba';
    if not found then raise exception 'T5 failed: urgent contact not saved'; end if;
end
$$;

-- T6 another elder's contact as urgent contact [refused]
do $$
begin
    update public.elders set urgent_contact_id = 'aaaaaaaa-0000-4000-8000-000000000003' where id = 'casa_prueba';
    raise exception 'T6 failed: another elder''s contact accepted';
exception when foreign_key_violation then null;
end
$$;

-- T7 deleting the urgent contact clears it (URGENCIA then calls face 1)
do $$
declare v uuid;
begin
    delete from public.elder_contacts where id = 'aaaaaaaa-0000-4000-8000-000000000002';
    select urgent_contact_id into v from public.elders where id = 'casa_prueba';
    if v is not null then raise exception 'T7 failed: urgent contact kept after delete'; end if;
end
$$;

-- T8 avatar index 0-4 only
do $$
begin
    update public.elder_contacts set avatar_index = 4 where id = 'aaaaaaaa-0000-4000-8000-000000000001';
    begin
        update public.elder_contacts set avatar_index = 5 where id = 'aaaaaaaa-0000-4000-8000-000000000001';
        raise exception 'T8 failed: avatar index 5 accepted';
    exception when check_violation then null;
    end;
end
$$;

-- T9 approved WhatsApp chats: names 1-40 characters, at most 10
do $$
begin
    update public.elders set whatsapp_photo_chats = array['Familia', 'Nietos'] where id = 'casa_prueba';
    begin
        update public.elders set whatsapp_photo_chats = array['  '] where id = 'casa_prueba';
        raise exception 'T9 failed: blank chat name accepted';
    exception when check_violation then null;
    end;
    begin
        update public.elders set whatsapp_photo_chats = (select array_agg('Chat ' || g) from generate_series(1, 11) g)
        where id = 'casa_prueba';
        raise exception 'T9 failed: 11 chats accepted';
    exception when check_violation then null;
    end;
end
$$;

-- T10 demo profile flag
do $$
begin
    update public.elders set is_demo = true where id = 'casa_prueba';
    if not found then raise exception 'T10 failed: demo flag not saved'; end if;
end
$$;

-- T11 the phone uploads an expired SMS, then updates it (same id); a stranger is only 'número desconocido'
do $$
declare n int;
begin
    insert into public.elder_expired_notices (elder_id, id, kind, sender, phone, body, known, happened_at, seen_at, expired_at)
    values ('casa_prueba', 'sms-1', 'sms', '600 000 009', '+34600000009', 'Cita el lunes a las 10:30 en el centro de salud.',
            false, now() - interval '13 hours', null, now() - interval '1 hour')
    on conflict (elder_id, id) do update set seen_at = excluded.seen_at;
    insert into public.elder_expired_notices (elder_id, id, kind, sender, phone, body, known, happened_at, seen_at, expired_at)
    values ('casa_prueba', 'sms-1', 'sms', '600 000 009', '+34600000009', 'Cita el lunes a las 10:30 en el centro de salud.',
            false, now() - interval '13 hours', now() - interval '3 hours', now() - interval '1 hour')
    on conflict (elder_id, id) do update set seen_at = excluded.seen_at;
    select count(*) into n from public.elder_expired_notices where elder_id = 'casa_prueba' and id = 'sms-1' and seen_at is not null
        and sender = 'número desconocido' and phone = '' and body = '';
    if n <> 1 then raise exception 'T11 failed: upsert did not land, or its text or the stranger''s number was kept'; end if;
end
$$;

-- T12 a message with a code keeps the time but never its text, nor a company's sender name
do $$
declare v_body text; v_sender text;
begin
    insert into public.elder_expired_notices (elder_id, id, kind, sender, body, happened_at, expired_at)
    values ('casa_prueba', 'sms-2', 'sms', 'BANCO', 'Su código de verificación es 482913', now() - interval '13 hours', now());
    select body, sender into v_body, v_sender from public.elder_expired_notices where id = 'sms-2';
    if v_body <> '' or v_sender <> 'número desconocido' then
        raise exception 'T12 failed: code or sender kept (%, %)', v_body, v_sender;
    end if;
end
$$;

-- T13 the old row is gone after the uploads above, and was never visible
do $$
declare n int;
begin
    select count(*) into n from public.elder_expired_notices where id = 'old-1';
    if n <> 0 then raise exception 'T13 failed: 8-day-old row visible'; end if;
end
$$;
reset role;
do $$
begin
    if exists (select 1 from public.elder_expired_notices where id = 'old-1') then
        raise exception 'T13 failed: 8-day-old row not pruned';
    end if;
end
$$;
set local role anon;

-- T14 a row that expired more than 7 days ago is skipped, and the rest of its batch lands
do $$
declare n int;
begin
    insert into public.elder_expired_notices (elder_id, id, kind, happened_at, expired_at)
    values ('casa_prueba', 'old-2', 'call', now() - interval '9 days', now() - interval '8 days'),
           ('casa_prueba', 'new-2', 'call', now() - interval '2 hours', now() - interval '1 hour')
    on conflict (elder_id, id) do update set expired_at = excluded.expired_at;
    if exists (select 1 from public.elder_expired_notices where id = 'old-2') then
        raise exception 'T14 failed: 8-day-old row stored';
    end if;
    select count(*) into n from public.elder_expired_notices where id = 'new-2';
    if n <> 1 then raise exception 'T14 failed: the batch was refused'; end if;
end
$$;

-- T15 another family's elder: not readable, not writable [RLS]
do $$
declare n int;
begin
    select count(*) into n from public.elder_expired_notices where elder_id = 'casa_otra';
    if n <> 0 then raise exception 'T15 failed: other family readable'; end if;
    begin
        insert into public.elder_expired_notices (elder_id, id, kind, happened_at, expired_at)
        values ('casa_otra', 'x-1', 'call', now() - interval '1 hour', now());
        raise exception 'T15 failed: other family writable';
    exception when insufficient_privilege then null;
    end;
end
$$;

-- T16 at most 60 rows per elder, the newest kept
do $$
declare n int;
begin
    insert into public.elder_expired_notices (elder_id, id, kind, happened_at, expired_at)
    select 'casa_prueba', 'bulk-' || g, 'call', now() - interval '2 days', now() - (g || ' minutes')::interval
    from generate_series(1, 70) g;
    select count(*) into n from public.elder_expired_notices where elder_id = 'casa_prueba';
    if n <> 60 then raise exception 'T16 failed: % rows kept', n; end if;
    if exists (select 1 from public.elder_expired_notices where id = 'bulk-70') then
        raise exception 'T16 failed: oldest row kept';
    end if;
end
$$;

-- T17 the family app removes one
do $$
begin
    delete from public.elder_expired_notices where elder_id = 'casa_prueba' and id = 'sms-1';
end
$$;

-- T18 a phone clock 11 minutes fast: the whole batch lands, times become the cloud's now.
-- Sent twice, like the phone's retry, so the update path is covered too. (Times newer than the
-- 60 rows of T16, so the prune keeps both.)
do $$
declare n int; i int;
begin
    for i in 1..2 loop
        insert into public.elder_expired_notices (elder_id, id, kind, sender, happened_at, seen_at, expired_at)
        values ('casa_prueba', 'fast-1', 'call', 'Paco', now() - interval '3 hours', null, now() - interval '10 seconds'),
               ('casa_prueba', 'fast-2', 'call', 'Pilar', now() + interval '5 minutes', now() + interval '8 minutes',
                now() + interval '11 minutes')
        on conflict (elder_id, id) do update
            set happened_at = excluded.happened_at, seen_at = excluded.seen_at, expired_at = excluded.expired_at;
    end loop;
    select count(*) into n from public.elder_expired_notices where id in ('fast-1', 'fast-2');
    if n <> 2 then raise exception 'T18 failed: % of 2 rows stored', n; end if;
    if exists (select 1 from public.elder_expired_notices where id = 'fast-2'
               and (expired_at > now() or happened_at > now() or seen_at > now())) then
        raise exception 'T18 failed: a time ahead of the cloud was kept';
    end if;
end
$$;

-- T19 no message text is ever stored: not a code, not an appointment, not an ordinary message
do $$
declare stored int; with_text int;
begin
    insert into public.elder_expired_notices (elder_id, id, kind, sender, body, happened_at, expired_at) values
        ('casa_prueba', 'en-1', 'sms', 'Google', 'G-123456 is your Google verification code', now() - interval '2 hours', now()),
        ('casa_prueba', 'es-1', 'sms', 'Pilar', 'Mamá, te llamo a la hora de comer. Un beso', now() - interval '2 hours', now()),
        ('casa_prueba', 'es-2', 'sms', 'Centro de salud', 'Cita con el cardiólogo el martes a las 9:00', now() - interval '2 hours', now());
    select count(*), count(*) filter (where body <> '') into stored, with_text
        from public.elder_expired_notices where id in ('en-1', 'es-1', 'es-2');
    if stored <> 3 then raise exception 'T19 failed: % of 3 rows stored', stored; end if;
    if with_text <> 0 then raise exception 'T19 failed: % texts kept', with_text; end if;
end
$$;

-- T20 a retry that brings the text back (upsert) or a later update of it: still empty
do $$
declare v_body text;
begin
    insert into public.elder_expired_notices (elder_id, id, kind, sender, body, happened_at, expired_at)
    values ('casa_prueba', 'es-1', 'sms', 'Pilar', 'Mamá, te llamo a la hora de comer. Un beso', now() - interval '2 hours', now())
    on conflict (elder_id, id) do update set body = excluded.body;
    select body into v_body from public.elder_expired_notices where id = 'es-1';
    if v_body <> '' then raise exception 'T20 failed: upsert kept the text (%)', v_body; end if;
    update public.elder_expired_notices set body = 'Te llamo luego' where id = 'es-1';
    select body into v_body from public.elder_expired_notices where id = 'es-1';
    if v_body <> '' then raise exception 'T20 failed: update kept the text (%)', v_body; end if;
end
$$;

reset role;

-- T21 even past the trigger (the owner with triggers off), a text is refused [check]
do $$
begin
    set local session_replication_role = replica;
    begin
        insert into public.elder_expired_notices (elder_id, id, kind, sender, phone, body, known, happened_at, expired_at)
        values ('casa_prueba', 'raw-1', 'sms', 'Pilar', '+34600000002', 'Hola', true, now() - interval '2 hours', now());
        raise exception 'T21 failed: a text was stored';
    exception when check_violation then null;
    end;
    set local session_replication_role = origin;
end
$$;

-- T22 the column the family apps no longer read is gone
do $$
begin
    if exists (select 1 from information_schema.columns
               where table_schema = 'public' and table_name = 'elder_expired_notices' and column_name = 'body_hidden') then
        raise exception 'T22 failed: body_hidden still exists';
    end if;
end
$$;

set local role anon;

-- T23 a contact keeps name and number; a stranger, a short code or a hidden number is only
-- 'número desconocido' with no number, on insert, on upsert and on a later update to unknown
do $$
declare v_sender text; v_phone text;
begin
    insert into public.elder_expired_notices (elder_id, id, kind, sender, phone, known, happened_at, expired_at) values
        ('casa_prueba', 'who-1', 'call', 'Pilar', '+34600000002', true, now() - interval '2 hours', now()),
        ('casa_prueba', 'who-2', 'call', '600 000 009', '+34600000009', false, now() - interval '2 hours', now()),
        ('casa_prueba', 'who-3', 'sms', '22123', '', false, now() - interval '2 hours', now()),
        ('casa_prueba', 'who-4', 'call', '', '', false, now() - interval '2 hours', now());
    select sender, phone into v_sender, v_phone from public.elder_expired_notices where id = 'who-1';
    if v_sender <> 'Pilar' or v_phone <> '+34600000002' then raise exception 'T23 failed: contact changed (%, %)', v_sender, v_phone; end if;
    if exists (select 1 from public.elder_expired_notices where id in ('who-2', 'who-3', 'who-4')
               and (sender <> 'número desconocido' or phone <> '')) then
        raise exception 'T23 failed: a stranger''s number or sender name was kept';
    end if;
    insert into public.elder_expired_notices (elder_id, id, kind, sender, phone, known, happened_at, expired_at)
    values ('casa_prueba', 'who-2', 'call', '600 000 009', '+34600000009', false, now() - interval '2 hours', now())
    on conflict (elder_id, id) do update set sender = excluded.sender, phone = excluded.phone;
    select sender, phone into v_sender, v_phone from public.elder_expired_notices where id = 'who-2';
    if v_sender <> 'número desconocido' or v_phone <> '' then raise exception 'T23 failed: upsert kept the number'; end if;
    update public.elder_expired_notices set known = false where id = 'who-1';
    select sender, phone into v_sender, v_phone from public.elder_expired_notices where id = 'who-1';
    if v_sender <> 'número desconocido' or v_phone <> '' then raise exception 'T23 failed: update to unknown kept the number'; end if;
end
$$;

reset role;

-- T24 even past the trigger, a stranger's number is refused [check]
do $$
begin
    set local session_replication_role = replica;
    begin
        insert into public.elder_expired_notices (elder_id, id, kind, sender, phone, known, happened_at, expired_at)
        values ('casa_prueba', 'raw-2', 'call', '600 000 009', '+34600000009', false, now() - interval '2 hours', now());
        raise exception 'T24 failed: a stranger''s number was stored';
    exception when check_violation then null;
    end;
    set local session_replication_role = origin;
end
$$;

select 'HOME V2 RULES OK' as result;
rollback;
