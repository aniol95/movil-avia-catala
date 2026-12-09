-- ============================================================================
-- Family photos: access rules test for 011 (run after 011_family_photos.sql)
--
--   psql "$DB_URL" -v ON_ERROR_STOP=1 -f backend/supabase/tests/family_photos_check.sql
--
-- Everything runs inside one transaction that is rolled back at the end, so it
-- leaves no file, row or elder behind. It creates its own elders: fotos_prueba
-- in the family of 002 and fotos_otra in a family of its own. Each case is a DO
-- block that raises 'Tn failed' on a wrong outcome; expected refusals are caught.
-- Prints PHOTO RULES OK when every case passes.
-- ============================================================================

\set ON_ERROR_STOP 1
begin;

-- Setup (as the owner) ------------------------------------------------------
insert into public.families (id, name)
values ('00000000-0000-0000-0000-0000000000f7', 'Fotos otra familia');
insert into public.elders (id, family_id, name) values
    ('fotos_prueba', '00000000-0000-0000-0000-000000000001', 'Prueba'),
    ('fotos_otra',   '00000000-0000-0000-0000-000000000001', 'Otra');

-- A file in the other family's folder, so T16 would see it without the family check.
-- The guard trigger refuses files outside the family for every role, so the elder
-- gets its file first and then moves to the other family (as an elder that leaves).
insert into storage.objects (bucket_id, name)
values ('family-photos', 'fotos_otra/album/eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee.jpg');
update public.elders set family_id = '00000000-0000-0000-0000-0000000000f7' where id = 'fotos_otra';

set local role anon;

-- T1 album file ok
do $$
begin
    insert into storage.objects (bucket_id, name)
    values ('family-photos', 'fotos_prueba/album/11111111-1111-4111-8111-111111111111.jpg');
end
$$;

-- T2 another family's folder [RLS]
do $$
begin
    insert into storage.objects (bucket_id, name)
    values ('family-photos', 'fotos_otra/album/22222222-2222-4222-8222-222222222222.jpg');
    raise exception 'T2 failed: file accepted in another family''s folder';
exception when insufficient_privilege then null;
end
$$;

-- T3 kind secret [RLS]
do $$
begin
    insert into storage.objects (bucket_id, name)
    values ('family-photos', 'fotos_prueba/secret/22222222-2222-4222-8222-222222222222.jpg');
    raise exception 'T3 failed: kind secret accepted';
exception when insufficient_privilege then null;
end
$$;

-- T4 .png [RLS]
do $$
begin
    insert into storage.objects (bucket_id, name)
    values ('family-photos', 'fotos_prueba/album/22222222-2222-4222-8222-222222222222.png');
    raise exception 'T4 failed: .png accepted';
exception when insufficient_privilege then null;
end
$$;

-- T5 ../ [RLS]
do $$
begin
    insert into storage.objects (bucket_id, name)
    values ('family-photos', 'fotos_prueba/../fotos_otra/album/22222222-2222-4222-8222-222222222222.jpg');
    raise exception 'T5 failed: ../ accepted';
exception when insufficient_privilege then null;
end
$$;

-- T6 uppercase uuid [RLS]
do $$
begin
    insert into storage.objects (bucket_id, name)
    values ('family-photos', 'fotos_prueba/album/2222AAAA-2222-4222-8222-222222222222.jpg');
    raise exception 'T6 failed: uppercase uuid accepted';
exception when insufficient_privilege then null;
end
$$;

-- T7 duplicate [23505]
do $$
begin
    insert into storage.objects (bucket_id, name)
    values ('family-photos', 'fotos_prueba/album/11111111-1111-4111-8111-111111111111.jpg');
    raise exception 'T7 failed: duplicate accepted';
exception when unique_violation then null;
end
$$;

-- T8 UPDATE moves nothing [0 rows]
do $$
declare n int;
begin
    update storage.objects
       set name = 'fotos_prueba/album/33333333-3333-4333-8333-333333333333.jpg'
     where bucket_id = 'family-photos'
       and name = 'fotos_prueba/album/11111111-1111-4111-8111-111111111111.jpg';
    get diagnostics n = row_count;
    if n <> 0 then
        raise exception 'T8 failed: update moved % file(s)', n;
    end if;
end
$$;

-- T9 row ok with a generated object_path
do $$
declare p text;
begin
    insert into public.elder_photos (id, elder_id, sender_name)
    values ('11111111-1111-4111-8111-111111111111', 'fotos_prueba', 'Pilar');
    select object_path into p from public.elder_photos
     where id = '11111111-1111-4111-8111-111111111111';
    if p is distinct from 'fotos_prueba/album/11111111-1111-4111-8111-111111111111.jpg' then
        raise exception 'T9 failed: object_path is %', p;
    end if;
end
$$;

-- T10 row without a file [RLS]
do $$
begin
    insert into public.elder_photos (id, elder_id, sender_name)
    values ('44444444-4444-4444-8444-444444444444', 'fotos_prueba', 'Pilar');
    raise exception 'T10 failed: row accepted without its file';
exception when insufficient_privilege then
    if sqlerrm not like '%row-level security%' then
        raise exception 'T10 failed: refused for another reason: %', sqlerrm;
    end if;
end
$$;

-- A second file (with room for its row) for T11-T13, so only the tested rule refuses.
do $$
begin
    insert into storage.objects (bucket_id, name)
    values ('family-photos', 'fotos_prueba/album/55555555-5555-4555-8555-555555555555.jpg');
end
$$;

-- T11 created_at sent [permission denied]
do $$
begin
    insert into public.elder_photos (id, elder_id, sender_name, created_at)
    values ('55555555-5555-4555-8555-555555555555', 'fotos_prueba', 'Pilar', now() - interval '9 days');
    raise exception 'T11 failed: created_at accepted';
exception when insufficient_privilege then
    if sqlerrm not like 'permission denied%' then
        raise exception 'T11 failed: refused for another reason: %', sqlerrm;
    end if;
end
$$;

-- T12 an 11-character sender [check]
do $$
begin
    insert into public.elder_photos (id, elder_id, sender_name)
    values ('55555555-5555-4555-8555-555555555555', 'fotos_prueba', 'Maximiliano');
    raise exception 'T12 failed: 11-character sender accepted';
exception when check_violation then null;
end
$$;

-- T13 U+202E in the sender [check]
do $$
begin
    insert into public.elder_photos (id, elder_id, sender_name)
    values ('55555555-5555-4555-8555-555555555555', 'fotos_prueba', 'Pi' || chr(8238) || 'lar');
    raise exception 'T13 failed: U+202E accepted';
exception when check_violation then null;
end
$$;

-- T14 UPDATE of a row [permission denied]
do $$
begin
    update public.elder_photos set sender_name = 'Otro'
     where id = '11111111-1111-4111-8111-111111111111';
    raise exception 'T14 failed: update allowed';
exception when insufficient_privilege then
    if sqlerrm not like 'permission denied%' then
        raise exception 'T14 failed: refused for another reason: %', sqlerrm;
    end if;
end
$$;

-- T15 retry ON CONFLICT [still 1 row]
do $$
declare n int;
begin
    insert into public.elder_photos (id, elder_id, sender_name)
    values ('11111111-1111-4111-8111-111111111111', 'fotos_prueba', 'Pilar')
    on conflict (id) do nothing;
    select count(*) into n from public.elder_photos
     where id = '11111111-1111-4111-8111-111111111111';
    if n <> 1 then
        raise exception 'T15 failed: % rows', n;
    end if;
end
$$;

-- T16 helpers on another family's elder [f,f,f]
do $$
declare a boolean; b boolean; c boolean;
begin
    select public.family_photo_exists('fotos_otra/album/eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee.jpg'),
           public.family_photo_room('fotos_otra/album/66666666-6666-4666-8666-666666666666.jpg'),
           public.elder_photos_room('fotos_otra', '66666666-6666-4666-8666-666666666666')
      into a, b, c;
    if a or b or c then
        raise exception 'T16 failed: helpers answered %,%,% for another family', a, b, c;
    end if;
end
$$;

-- T17 path check on elder_contacts.photo_url: valid path and null ok, others [check]
do $$
begin
    insert into public.elder_contacts (elder_id, name, phone, photo_url)
    values ('fotos_prueba', 'Con foto', '600000001',
            'fotos_prueba/contacts/77777777-7777-4777-8777-777777777777.jpg');
    insert into public.elder_contacts (elder_id, name, phone, photo_url)
    values ('fotos_prueba', 'Sin foto', '600000002', null);
    begin
        insert into public.elder_contacts (elder_id, name, phone, photo_url)
        values ('fotos_prueba', 'Url', '600000003', 'https://x/y.jpg');
        raise exception 'T17 failed: URL accepted';
    exception when check_violation then null;
    end;
    begin
        insert into public.elder_contacts (elder_id, name, phone, photo_url)
        values ('fotos_prueba', 'Ajena', '600000004',
                'fotos_otra/contacts/77777777-7777-4777-8777-777777777777.jpg');
        raise exception 'T17 failed: another elder''s path accepted';
    exception when check_violation then null;
    end;
    begin
        insert into public.elder_contacts (elder_id, name, phone, photo_url)
        values ('fotos_prueba', 'Caja', '600000005',
                'fotos_prueba/reminders/77777777-7777-4777-8777-777777777777.jpg');
        raise exception 'T17 failed: a box path accepted as a face';
    exception when check_violation then null;
    end;
end
$$;

-- T18 path check on elder_reminders.pillbox_photo_url: valid path and null ok, others [check]
do $$
begin
    insert into public.elder_reminders (elder_id, time_hm, title, pillbox_photo_url)
    values ('fotos_prueba', '09:00', 'Con caja',
            'fotos_prueba/reminders/88888888-8888-4888-8888-888888888888.jpg');
    insert into public.elder_reminders (elder_id, time_hm, title, pillbox_photo_url)
    values ('fotos_prueba', '10:00', 'Sin caja', null);
    begin
        insert into public.elder_reminders (elder_id, time_hm, title, pillbox_photo_url)
        values ('fotos_prueba', '11:00', 'Url', 'https://x/y.jpg');
        raise exception 'T18 failed: URL accepted';
    exception when check_violation then null;
    end;
    begin
        insert into public.elder_reminders (elder_id, time_hm, title, pillbox_photo_url)
        values ('fotos_prueba', '12:00', 'Cara', 'fotos_prueba/contacts/88888888-8888-4888-8888-888888888888.jpg');
        raise exception 'T18 failed: a face path accepted as a box';
    exception when check_violation then null;
    end;
end
$$;

-- T19 SQL delete of a file [protect_delete]
do $$
begin
    delete from storage.objects
     where bucket_id = 'family-photos'
       and name = 'fotos_prueba/album/11111111-1111-4111-8111-111111111111.jpg';
    raise exception 'T19 failed: SQL delete allowed';
exception when insufficient_privilege then
    if sqlerrm not like 'Direct deletion%' then
        raise exception 'T19 failed: refused for another reason: %', sqlerrm;
    end if;
end
$$;

-- T28 one insert of many album rows cannot pass the 60-row cap [RLS]
-- (60 new files and 60 new rows on top of T9's row; the block rolls back as a whole)
do $$
begin
    create temp table t28_ids on commit drop as
        select gen_random_uuid() as id from generate_series(1, 60);
    insert into storage.objects (bucket_id, name)
        select 'family-photos', 'fotos_prueba/album/' || id::text || '.jpg' from t28_ids;
    insert into public.elder_photos (id, elder_id, sender_name)
        select id, 'fotos_prueba', '' from t28_ids;
    raise exception 'T28 failed: one insert added % rows past the cap',
        (select count(*) from public.elder_photos where elder_id = 'fotos_prueba');
exception when insufficient_privilege then null;
end
$$;

reset role;

-- T29 sender check (applies to every role): hostile characters refused, names kept
do $$
declare
    bad text[] := array[chr(8232), chr(8233), chr(8298), chr(65529), chr(917569),
                        chr(12644), chr(4447), chr(10240), chr(847), chr(8238), chr(8203)];
    good text[] := array['Jos' || chr(233) || ' M' || chr(170), 'O''Neil-Ru' || chr(237),
                         chr(917) || chr(955) || chr(941) || chr(957) || chr(951),
                         chr(1054) || chr(1083) || chr(1100) || chr(1075) || chr(1072)];
    c text;
begin
    foreach c in array bad loop
        begin
            insert into public.elder_photos (id, elder_id, sender_name)
            values (gen_random_uuid(), 'fotos_prueba', 'Pi' || c || 'lar');
            raise exception 'T29 failed: U+% accepted', to_hex(ascii(c));
        exception when check_violation then null;
        end;
    end loop;
    foreach c in array good loop
        begin
            insert into public.elder_photos (id, elder_id, sender_name)
            values ('29292929-2929-4929-8929-292929292929', 'fotos_prueba', c);
            delete from public.elder_photos where id = '29292929-2929-4929-8929-292929292929';
        exception when check_violation then
            raise exception 'T29 failed: % refused', c;
        end;
    end loop;
end
$$;

-- T30 the guard trigger binds the owner role too (storage writes signed, TUS, S3 and
-- copy uploads as its own admin role, which skips the policies)
do $$
declare
    n int;
    t text;
    cases text[][] := array[
        ['fotos_otra/contacts/30303030-3030-4030-8030-303030303031.jpg', '{"mimetype":"image/jpeg"}', '{}'],
        ['fotos_prueba/contacts/30303030-3030-4030-8030-303030303032.png', '{"mimetype":"image/jpeg"}', '{}'],
        ['fotos_prueba/secret/30303030-3030-4030-8030-303030303033.jpg', '{"mimetype":"image/jpeg"}', '{}'],
        ['fotos_prueba/contacts/30303030-3030-4030-8030-303030303034.jpg', '{"mimetype":"image/jpeg","contentEncoding":"gzip"}', '{}'],
        ['fotos_prueba/contacts/30303030-3030-4030-8030-303030303035.jpg', '{"mimetype":"text/html"}', '{}'],
        ['fotos_prueba/contacts/30303030-3030-4030-8030-303030303036.jpg', '{"mimetype":"image/jpeg"}',
         '{"x":"' || repeat('a', 300) || '"}']];
begin
    for n in 1 .. array_length(cases, 1) loop
        begin
            insert into storage.objects (bucket_id, name, metadata, user_metadata)
            values ('family-photos', cases[n][1], cases[n][2]::jsonb, cases[n][3]::jsonb);
            raise exception 'T30 failed: case % accepted', n;
        exception when insufficient_privilege then
            if sqlerrm not like 'new row violates row-level security policy%' then
                raise exception 'T30 failed: case % refused with another message: %', n, sqlerrm;
            end if;
        end;
    end loop;
    -- Allowed: no encoding or identity, a JPEG type with parameters, small user metadata.
    insert into storage.objects (bucket_id, name, metadata, user_metadata)
    values ('family-photos', 'fotos_prueba/contacts/30303030-3030-4030-8030-303030303037.jpg',
            '{"mimetype":"image/jpeg; q=1","contentEncoding":"identity"}', '{"a":"b"}');
    -- Rename, move and new bytes are refused; storage bookkeeping is not, also for a
    -- file whose elder left the family.
    foreach t in array array['name', 'version', 'bucket'] loop
        begin
            if t = 'name' then
                update storage.objects set name = 'fotos_prueba/contacts/30303030-3030-4030-8030-303030303038.jpg'
                 where bucket_id = 'family-photos' and name = 'fotos_prueba/contacts/30303030-3030-4030-8030-303030303037.jpg';
            elsif t = 'version' then
                update storage.objects set version = gen_random_uuid()::text
                 where bucket_id = 'family-photos' and name = 'fotos_prueba/contacts/30303030-3030-4030-8030-303030303037.jpg';
            else
                update storage.objects set bucket_id = 'family-photos-x'
                 where bucket_id = 'family-photos' and name = 'fotos_prueba/contacts/30303030-3030-4030-8030-303030303037.jpg';
            end if;
            raise exception 'T30 failed: % change accepted', t;
        exception when insufficient_privilege then null;
                  when foreign_key_violation then
                      raise exception 'T30 failed: % change reached the foreign key', t;
        end;
    end loop;
    update storage.objects set last_accessed_at = now()
     where bucket_id = 'family-photos'
       and name in ('fotos_prueba/contacts/30303030-3030-4030-8030-303030303037.jpg',
                    'fotos_otra/album/eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee.jpg');
    get diagnostics n = row_count;
    if n <> 2 then
        raise exception 'T30 failed: bookkeeping update touched % rows', n;
    end if;
end
$$;

set local role anon;

-- Fill the album to 60 rows (each with its file): 61 files, 60 rows.
do $$
declare u uuid;
begin
    while (select count(*) from public.elder_photos where elder_id = 'fotos_prueba') < 60 loop
        u := gen_random_uuid();
        insert into storage.objects (bucket_id, name)
        values ('family-photos', 'fotos_prueba/album/' || u::text || '.jpg');
        insert into public.elder_photos (id, elder_id, sender_name) values (u, 'fotos_prueba', '');
    end loop;
end
$$;

-- T21 retry at 60 rows [ok]
do $$
begin
    insert into public.elder_photos (id, elder_id, sender_name)
    values ('11111111-1111-4111-8111-111111111111', 'fotos_prueba', 'Pilar')
    on conflict (id) do nothing;
end
$$;

-- T22 61st row, its file present [RLS]
do $$
begin
    insert into public.elder_photos (id, elder_id, sender_name)
    values ('55555555-5555-4555-8555-555555555555', 'fotos_prueba', 'Pilar');
    raise exception 'T22 failed: 61st row accepted';
exception when insufficient_privilege then null;
end
$$;

-- Fill the album folder to 80 files.
do $$
begin
    while (select count(*) from storage.objects
            where bucket_id = 'family-photos' and name like 'fotos\_prueba/album/%') < 80 loop
        insert into storage.objects (bucket_id, name)
        values ('family-photos', 'fotos_prueba/album/' || gen_random_uuid()::text || '.jpg');
    end loop;
end
$$;

-- T23 81st album file [RLS]
do $$
begin
    insert into storage.objects (bucket_id, name)
    values ('family-photos', 'fotos_prueba/album/99999999-9999-4999-8999-999999999999.jpg');
    raise exception 'T23 failed: 81st album file accepted';
exception when insufficient_privilege then null;
end
$$;

-- T24 duplicate at the cap [23505]
do $$
begin
    insert into storage.objects (bucket_id, name)
    values ('family-photos', 'fotos_prueba/album/11111111-1111-4111-8111-111111111111.jpg');
    raise exception 'T24 failed: duplicate at the cap accepted';
exception when unique_violation then null;
end
$$;

-- T31 the 81st album file is refused for the owner role too (guard trigger), and a
-- duplicate at the cap still reads as "already exists"
reset role;
do $$
begin
    begin
        insert into storage.objects (bucket_id, name)
        values ('family-photos', 'fotos_prueba/album/31313131-3131-4131-8131-313131313131.jpg');
        raise exception 'T31 failed: 81st album file accepted for the owner';
    exception when insufficient_privilege then null;
    end;
    begin
        insert into storage.objects (bucket_id, name)
        values ('family-photos', 'fotos_prueba/album/11111111-1111-4111-8111-111111111111.jpg');
        raise exception 'T31 failed: duplicate at the cap accepted for the owner';
    exception when unique_violation then null;
    end;
end
$$;
set local role anon;

-- T25 contacts folder still open
do $$
begin
    insert into storage.objects (bucket_id, name)
    values ('family-photos', 'fotos_prueba/contacts/77777777-7777-4777-8777-777777777777.jpg');
end
$$;

-- T26 album row delete
do $$
declare n int;
begin
    delete from public.elder_photos where id = '11111111-1111-4111-8111-111111111111';
    get diagnostics n = row_count;
    if n <> 1 then
        raise exception 'T26 failed: % rows deleted', n;
    end if;
end
$$;

-- T27 the guard of 011 refuses anon
do $$
begin
    begin
        if not exists (select 1 from pg_roles
                       where rolname = current_user and (rolbypassrls or rolsuper)) then
            raise exception '011 must run as a role that bypasses row level security (postgres)'
                using errcode = '42501';
        end if;
        raise exception 'T27 failed: the guard let % through', current_user;
    exception when insufficient_privilege then null;
    end;
end
$$;

reset role;
\echo PHOTO RULES OK
rollback;
