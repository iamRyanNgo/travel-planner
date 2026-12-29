-- WhereToNext — v23 migration: where you are each day
-- Run in: Supabase Dashboard → SQL Editor (safe to re-run; it only adds)
--
-- day_places: which of the trip's places you're in on a day, as {"2027-05-20": "Lisbon, Portugal"}.
-- Only days somebody picked are in it. The app still works out the others from that night's
-- accommodation or from the day's plans. Until this has been run the app shows what it worked
-- out, and doesn't offer to change it.
--
-- No new rules are needed: a trip can already only be changed by its owner and editors, and
-- read by the people on it. The public page lists its fields one by one (wtn_get_shared_trip),
-- so it doesn't get this.

alter table public.wtn_trips add column if not exists day_places jsonb not null default '{}'::jsonb;

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'wtn_trips_day_places_ok') then
    alter table public.wtn_trips add constraint wtn_trips_day_places_ok
      check (jsonb_typeof(day_places) = 'object' and octet_length(day_places::text) < 40000);
  end if;
end $$;

-- A copied trip keeps them. This is the function from v18 with day_places added, so run this
-- file again after running v18 again. Who may call it stays as v18 set it.
create or replace function wtn_clone_trip(p_trip_id uuid, p_new_name text)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_new uuid;
begin
  if not wtn_can_read(p_trip_id) then raise exception 'Access denied'; end if;
  insert into wtn_trips (owner_id, name, emoji, destination, country, destinations, start_date, end_date, currency, gradient_idx, banner_url, travelers, notes, emergency_contacts, day_places)
  select auth.uid(), p_new_name, emoji, destination, country, destinations, start_date, end_date, currency, gradient_idx, banner_url, travelers, notes, emergency_contacts, day_places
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
