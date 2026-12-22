-- WhereToNext — v18 migration: security fixes (December 2026 check)
-- Run in: Supabase Dashboard → SQL Editor. Safe to re-run. Deletes nothing.
--
-- RUN THIS LAST. If you ever re-run an older file from this folder, run this one
-- again afterwards: several older files bring back the rules replaced here.
--
-- What it closes:
--   1  Anyone who signed in could approve themselves, and change their own email
--      in the member list to someone else's.
--   2  People could edit or delete their own access request, or mark it approved.
--   3  A viewer could open an "edit" invite link and become an editor.
--   4  Someone removed from a trip could come straight back with the old link.
--   5  An editor could change the invite link and the public link. Owner only now.
--   6  The public link sent booking codes, seats, prices and notes along with the
--      plan. The page never showed them, but anyone with the link could read them.
--   7  The account lookup worked for people who weren't signed in.
--   8  Taking someone's approval away didn't stop them reading other people's trips.
--   9  Cover pictures could be any file of any size.
--
-- What it mends on the way:
--   - Signing in with a username no longer blanks that person's name.
--   - A copied trip keeps its extra destinations, map pins and train/bus/ferry types.
--   - Adds the v9 columns (known traveler number, redress number, memberships),
--     which were never added to this database.
--
-- Admin checks read the email from the sign-in token, as in the older files.

begin;

-- ── Columns the functions below rely on (each mirrors the migration that added it) ──
alter table wtn_trips   add column if not exists banner_url   text;
alter table wtn_trips   add column if not exists invite_token uuid unique default gen_random_uuid();
alter table wtn_trips   add column if not exists invite_role  text not null default 'viewer' check (invite_role in ('viewer','editor'));
alter table wtn_trips   add column if not exists destinations jsonb default '[]';
alter table wtn_trips   add column if not exists share_token  uuid;
alter table wtn_flights add column if not exists mode         text default 'flight';
alter table wtn_flights add column if not exists region       text;
alter table wtn_events  add column if not exists transport    text;
alter table wtn_events  add column if not exists region       text;
alter table wtn_events  add column if not exists lat          double precision;
alter table wtn_events  add column if not exists lng          double precision;
alter table wtn_stays   add column if not exists region       text;
alter table wtn_stays   add column if not exists lat          double precision;
alter table wtn_stays   add column if not exists lng          double precision;
alter table wtn_budget_items    add column if not exists currency              text;
alter table wtn_travelers       add column if not exists known_traveler_number text;
alter table wtn_travelers       add column if not exists redress_number        text;
alter table wtn_travelers       add column if not exists memberships           text;
alter table wtn_saved_travelers add column if not exists known_traveler_number text;
alter table wtn_saved_travelers add column if not exists redress_number        text;
alter table wtn_saved_travelers add column if not exists memberships           text;

-- ── Rules v12 and v17 removed, in case an older file brought them back ──
drop policy if exists wtn_profiles_approved_read on wtn_profiles;
drop policy if exists wtn_members_self           on wtn_trip_members;
drop policy if exists wtn_members_owner          on wtn_trip_members;
create policy wtn_members_owner on wtn_trip_members
  for all to authenticated using (wtn_is_owner(trip_id)) with check (wtn_is_owner(trip_id));

-- ── 1. Profiles: you may read yours. Only the sign-in trigger and the admin write them ──
drop policy if exists wtn_profiles_self       on wtn_profiles;
drop policy if exists wtn_profiles_self_read  on wtn_profiles;
create policy wtn_profiles_self_read on wtn_profiles
  for select to authenticated using (id = (select auth.uid()));

-- Google sends a name and picture; username accounts send neither, and that
-- used to overwrite the name they had with nothing at every sign-in.
create or replace function wtn_handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.wtn_profiles (id, email, name, picture, approved)
  values (
    new.id,
    new.email,
    new.raw_user_meta_data->>'full_name',
    new.raw_user_meta_data->>'avatar_url',
    new.email = 'ryan.ngo94@gmail.com'
  )
  on conflict (id) do update set
    email   = excluded.email,
    name    = coalesce(excluded.name, wtn_profiles.name),
    picture = coalesce(excluded.picture, wtn_profiles.picture);
  return new;
end $$;

-- ── 2. Access requests: send one, read your own. Only the admin decides ──
drop policy if exists wtn_req_self      on wtn_access_requests;
drop policy if exists wtn_req_self_read on wtn_access_requests;
drop policy if exists wtn_req_self_send on wtn_access_requests;
create policy wtn_req_self_read on wtn_access_requests
  for select to authenticated using (user_id = (select auth.uid()));
create policy wtn_req_self_send on wtn_access_requests
  for insert to authenticated with check (
    user_id = (select auth.uid()) and status = 'pending' and reviewed_at is null
    and char_length(coalesce(message, '')) <= 2000
  );
-- One waiting request per person. Skipped, not failed, if there are doubles already.
do $$ begin
  create unique index if not exists wtn_req_one_pending on wtn_access_requests (user_id) where status = 'pending';
exception when unique_violation then
  raise notice 'Some people have two waiting requests; the one-per-person rule was skipped.';
end $$;

-- ── 8. Reading needs approval too, so un-approving someone is a real off switch ──
create or replace function wtn_can_read(trip uuid) returns boolean
language sql security definer stable set search_path = public as $$
  select wtn_is_approved() and exists (
    select 1 from wtn_trips t where t.id = trip and (
      t.owner_id = auth.uid() or
      exists (select 1 from wtn_trip_members m where m.trip_id = t.id and m.user_id = auth.uid())
    )
  )
$$;

create or replace function wtn_can_write(trip uuid) returns boolean
language sql security definer stable set search_path = public as $$
  select wtn_is_approved() and exists (
    select 1 from wtn_trips t where t.id = trip and (
      t.owner_id = auth.uid() or
      exists (select 1 from wtn_trip_members m where m.trip_id = t.id and m.user_id = auth.uid() and m.role = 'editor')
    )
  )
$$;

-- ── 3. Joining by link never changes the role of someone already on the trip ──
create or replace function wtn_join_by_invite(p_token uuid)
returns json language plpgsql security definer set search_path = public as $$
declare v_trip wtn_trips; v_role text;
begin
  if auth.uid() is null or not wtn_is_approved() then
    return json_build_object('error', 'Your account needs to be approved first');
  end if;
  select * into v_trip from wtn_trips where invite_token = p_token;
  if not found then return json_build_object('error', 'Invalid or expired invite link'); end if;
  if v_trip.owner_id = auth.uid() then
    return json_build_object('trip_id', v_trip.id::text, 'trip_name', v_trip.name, 'already_owner', true);
  end if;
  insert into wtn_trip_members (trip_id, user_id, role)
  values (v_trip.id, auth.uid(), v_trip.invite_role)
  on conflict (trip_id, user_id) do nothing;
  select role into v_role from wtn_trip_members where trip_id = v_trip.id and user_id = auth.uid();
  return json_build_object('trip_id', v_trip.id::text, 'trip_name', v_trip.name, 'role', v_role);
end $$;

-- ── 5. Who owns a trip, its invite link and its public link are the owner's to change ──
-- pg_trigger_depth() > 1 is the trigger below changing the link, not a person.
-- auth.uid() is empty in the SQL Editor, which is allowed.
create or replace function wtn_guard_trip_update() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null and auth.uid() is distinct from old.owner_id and pg_trigger_depth() < 2 and (
       new.owner_id     is distinct from old.owner_id
    or new.invite_token is distinct from old.invite_token
    or new.invite_role  is distinct from old.invite_role
    or new.share_token  is distinct from old.share_token
  ) then
    raise exception 'only the trip owner may change that';
  end if;
  return new;
end $$;
drop trigger if exists wtn_trips_guard on wtn_trips;
create trigger wtn_trips_guard before update on wtn_trips
  for each row execute function wtn_guard_trip_update();

-- ── 4. The link someone knew stops working when they are removed ──
-- Also when a viewer leaves a trip whose link lets people edit: otherwise
-- leaving and rejoining would be a way to become an editor.
create or replace function wtn_retire_invite() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update wtn_trips set invite_token = gen_random_uuid()
   where id = old.trip_id and invite_token is not null
     and (old.user_id is distinct from auth.uid() or (old.role = 'viewer' and invite_role = 'editor'));
  return null;
end $$;
drop trigger if exists wtn_members_retire_invite on wtn_trip_members;
create trigger wtn_members_retire_invite after delete on wtn_trip_members
  for each row execute function wtn_retire_invite();

-- ── 6. The public link sends what the public page shows, and nothing else ──
create or replace function wtn_get_shared_trip(p_token uuid)
returns jsonb language plpgsql security definer stable set search_path = public as $$
declare t wtn_trips;
begin
  if p_token is null then return null; end if;
  select * into t from wtn_trips where share_token = p_token;
  if not found then return null; end if;
  return jsonb_build_object(
    'trip', jsonb_build_object(
      'id', t.id, 'name', t.name, 'emoji', t.emoji, 'destination', t.destination,
      'country', t.country, 'destinations', t.destinations, 'start_date', t.start_date,
      'end_date', t.end_date, 'gradient_idx', t.gradient_idx, 'banner_url', t.banner_url,
      'notes', t.notes),
    'events', coalesce((select jsonb_agg(jsonb_build_object(
        'date', e.date, 'time', e.time, 'category', e.category, 'title', e.title, 'location', e.location) order by e.date, e.time)
      from wtn_events e where e.trip_id = t.id and e.date is not null), '[]'),
    'flights', coalesce((select jsonb_agg(jsonb_build_object(
        'depart_date', f.depart_date, 'depart_time', f.depart_time, 'arrive_date', f.arrive_date, 'arrive_time', f.arrive_time,
        'from_airport', f.from_airport, 'to_airport', f.to_airport, 'airline', f.airline, 'mode', f.mode) order by f.depart_date, f.depart_time)
      from wtn_flights f where f.trip_id = t.id), '[]'),
    'stays', coalesce((select jsonb_agg(jsonb_build_object(
        'name', s.name, 'address', s.address, 'check_in', s.check_in, 'check_out', s.check_out) order by s.check_in)
      from wtn_stays s where s.trip_id = t.id), '[]')
  );
end $$;

-- ── 7. Looking someone up by email is for approved people ──
create or replace function wtn_find_user_by_email(p_email text)
returns table(id uuid, name text, approved boolean)
language sql security definer stable set search_path = public as $$
  select p.id, p.name, p.approved
  from wtn_profiles p
  where wtn_is_approved() and lower(p.email) = lower(trim(p_email))
  limit 1
$$;

-- ── Copying a trip: approved people only, and nothing left behind ──
-- Booking codes, who paid and insurance stay out of the copy, as before.
create or replace function wtn_clone_trip(p_trip_id uuid, p_new_name text)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_new uuid;
begin
  if not wtn_can_read(p_trip_id) then raise exception 'Access denied'; end if;
  insert into wtn_trips (owner_id, name, emoji, destination, country, destinations, start_date, end_date, currency, gradient_idx, banner_url, travelers, notes, emergency_contacts)
  select auth.uid(), p_new_name, emoji, destination, country, destinations, start_date, end_date, currency, gradient_idx, banner_url, travelers, notes, emergency_contacts
  from wtn_trips where id = p_trip_id returning id into v_new;
  insert into wtn_events (trip_id, title, category, date, time, duration, location, address, cost, currency, confirmed, url, notes, transport, region, lat, lng)
  select v_new, title, category, date, time, duration, location, address, cost, currency, false, url, notes, transport, region, lat, lng from wtn_events where trip_id = p_trip_id;
  insert into wtn_flights (trip_id, mode, from_airport, to_airport, airline, flight_num, depart_date, depart_time, arrive_date, arrive_time, seat, terminal, cost, confirmed, notes, region)
  select v_new, mode, from_airport, to_airport, airline, flight_num, depart_date, depart_time, arrive_date, arrive_time, seat, terminal, cost, false, notes, region from wtn_flights where trip_id = p_trip_id;
  insert into wtn_stays (trip_id, name, type, check_in, check_in_time, check_out, check_out_time, address, phone, cost, confirmed, notes, region, lat, lng)
  select v_new, name, type, check_in, check_in_time, check_out, check_out_time, address, phone, cost, false, notes, region, lat, lng from wtn_stays where trip_id = p_trip_id;
  insert into wtn_pack_items (trip_id, name, category, qty, notes, packed)
  select v_new, name, category, qty, notes, false from wtn_pack_items where trip_id = p_trip_id;
  insert into wtn_budget_items (trip_id, name, category, planned, actual, notes, currency)
  select v_new, name, category, planned, 0, notes, currency from wtn_budget_items where trip_id = p_trip_id;
  return v_new;
end $$;

-- ── 9. File storage ──
update storage.buckets
   set file_size_limit = 5242880, allowed_mime_types = array['image/jpeg','image/png','image/webp']
 where id = 'wtn-banners';

-- The pictures still show for everyone (the bucket is public). What goes away is
-- the ability to list everybody's files.
drop policy if exists wtn_banners_read   on storage.objects;
drop policy if exists wtn_banners_insert on storage.objects;
create policy wtn_banners_read on storage.objects for select to authenticated
  using (bucket_id = 'wtn-banners' and (storage.foldername(name))[1] = (select auth.uid())::text);
create policy wtn_banners_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'wtn-banners' and (storage.foldername(name))[1] = (select auth.uid())::text and wtn_is_approved());

-- case, not and: the folder is only read as a trip id for files that are in this bucket
drop policy if exists wtn_docs_storage_r on storage.objects;
drop policy if exists wtn_docs_storage_i on storage.objects;
drop policy if exists wtn_docs_storage_d on storage.objects;
create policy wtn_docs_storage_r on storage.objects for select to authenticated
  using (case when bucket_id = 'wtn-docs' then wtn_can_read(split_part(name, '/', 1)::uuid) else false end);
create policy wtn_docs_storage_i on storage.objects for insert to authenticated
  with check (case when bucket_id = 'wtn-docs' then wtn_can_write(split_part(name, '/', 1)::uuid) else false end);
create policy wtn_docs_storage_d on storage.objects for delete to authenticated
  using (case when bucket_id = 'wtn-docs' then wtn_can_write(split_part(name, '/', 1)::uuid) else false end);

-- ── Every remaining rule and function: signed-in people only ──
-- The one thing a visitor without an account can call is the public trip page.
do $$
declare p record; f record;
begin
  for p in select tablename, policyname from pg_policies
            where schemaname = 'public' and tablename like 'wtn\_%' and policyname like 'wtn\_%' loop
    execute format('alter policy %I on public.%I to authenticated', p.policyname, p.tablename);
  end loop;
  for f in select pr.oid::regprocedure as sig, pr.proname, pr.prorettype = 'trigger'::regtype as is_trigger
             from pg_proc pr where pr.pronamespace = 'public'::regnamespace and pr.proname like 'wtn\_%' loop
    execute format('revoke execute on function %s from public, anon, authenticated', f.sig);
    if f.is_trigger then continue; end if;  -- triggers run by themselves; nobody calls them
    execute format('grant execute on function %s to authenticated', f.sig);
    if f.proname = 'wtn_get_shared_trip' then
      execute format('grant execute on function %s to anon', f.sig);
    end if;
  end loop;
end $$;

-- ── Lookups by trip and by person, so they stay quick as trips grow ──
create index if not exists wtn_events_trip_idx       on wtn_events (trip_id);
create index if not exists wtn_flights_trip_idx      on wtn_flights (trip_id);
create index if not exists wtn_stays_trip_idx        on wtn_stays (trip_id);
create index if not exists wtn_pack_items_trip_idx   on wtn_pack_items (trip_id);
create index if not exists wtn_budget_items_trip_idx on wtn_budget_items (trip_id);
create index if not exists wtn_travelers_trip_idx    on wtn_travelers (trip_id);
create index if not exists wtn_trip_docs_trip_idx    on wtn_trip_docs (trip_id);
create index if not exists wtn_comments_trip_idx     on wtn_comments (trip_id);
create index if not exists wtn_votes_trip_idx        on wtn_votes (trip_id);
create index if not exists wtn_trip_members_user_idx on wtn_trip_members (user_id);
create index if not exists wtn_trips_owner_idx       on wtn_trips (owner_id);
create index if not exists wtn_saved_trav_owner_idx  on wtn_saved_travelers (owner_id);

commit;

-- One row back means it worked.
select 'v18 is in place' as result,
       (select count(*) from wtn_profiles where approved) as approved_people,
       (select count(*) from wtn_trips) as trips;
