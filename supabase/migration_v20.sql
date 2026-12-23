-- WhereToNext — v20 migration: whose job it is, and by when
-- Run in: Supabase Dashboard → SQL Editor (safe to re-run; it only adds)
--
-- due_on:  the day something has to be confirmed or paid by.
-- todo_by: the person on the trip who said they'd do it.
--
-- Both are optional, on everything that can be booked or paid for. The app shows them
-- under "Before you go" and reminds that person in the last week. Until this has been
-- run, the two fields simply aren't offered.
--
-- No new rules are needed: these tables already let only the trip's owner and editors
-- change them, and only people on the trip read them. The public page lists its fields
-- one by one (wtn_get_shared_trip) and a copied trip does too, so neither gets these.

do $$
declare t text;
begin
  foreach t in array array['wtn_flights', 'wtn_stays', 'wtn_events', 'wtn_budget_items'] loop
    execute format('alter table public.%I add column if not exists due_on date', t);
    execute format('alter table public.%I add column if not exists todo_by uuid references public.wtn_profiles(id) on delete set null', t);
  end loop;
end $$;
