-- WhereToNext — v21 migration: passport and traveler numbers, locked
-- Run in: Supabase Dashboard → SQL Editor, after v18 (safe to re-run)
--
-- Passport, Known Traveler and redress numbers are scrambled in the tables. The key is
-- in Supabase's Vault, which keeps it apart from the data: a copy of the database, or a
-- backup of it, shows "lock1." and gibberish. Only the trip's owner could ever read
-- them, and still can, through wtn_open_numbers(). Whoever can sign in to Supabase
-- itself can still open them.
--
-- The app works before and after this has run.

begin;

create schema if not exists private;
revoke all on schema private from public, anon, authenticated;

do $$
begin
  if not exists (select 1 from vault.secrets where name = 'number_lock') then
    perform vault.create_secret(encode(extensions.gen_random_bytes(32), 'hex'), 'number_lock', 'Locks passport and traveler numbers');
  end if;
end $$;

-- Every trip has its own version of the key, so locked text copied from one
-- can't be opened from another.
create or replace function private.number_key(p_scope uuid)
returns text language plpgsql stable security definer set search_path = '' as $$
declare k text;
begin
  select decrypted_secret into k from vault.decrypted_secrets where name = 'number_lock';
  if k is null then raise exception 'The key for locked numbers is missing'; end if;
  return encode(extensions.hmac(p_scope::text, k, 'sha256'), 'hex');
end $$;

-- Text that can't be opened comes back as it is, never as nothing: a form that
-- showed an empty box would save an empty box over it.
create or replace function private.open_text(p text, p_scope uuid)
returns text language plpgsql stable security definer set search_path = '' as $$
begin
  if p is null or p not like 'lock1.%' then return p; end if;
  return extensions.pgp_sym_decrypt(decode(substr(p, 7), 'base64'), private.number_key(p_scope));
exception when others then return p;
end $$;

-- What's locked already stays as it is, so a page from before this that sends it back does no harm.
create or replace function private.lock_text(p text, p_scope uuid)
returns text language plpgsql volatile security definer set search_path = '' as $$
begin
  if p is null or p = '' then return p; end if;
  if p like 'lock1.%' and private.open_text(p, p_scope) is distinct from p then return p; end if;
  return 'lock1.' || translate(encode(extensions.pgp_sym_encrypt(p, private.number_key(p_scope),
    'cipher-algo=aes256, s2k-mode=1, compress-algo=0'), 'base64'), E'\n', '');
end $$;

create or replace function private.lock_traveler()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_new uuid; v_old uuid;
begin
  if tg_table_name = 'wtn_saved_travelers' then v_new := new.owner_id; else v_new := new.trip_id; end if;
  if tg_op = 'UPDATE' then
    if tg_table_name = 'wtn_saved_travelers' then v_old := old.owner_id; else v_old := old.trip_id; end if;
    if v_old is distinct from v_new then -- it moves to a trip with another key
      new.passport_number       := private.open_text(new.passport_number, v_old);
      new.known_traveler_number := private.open_text(new.known_traveler_number, v_old);
      new.redress_number        := private.open_text(new.redress_number, v_old);
    end if;
  end if;
  new.passport_number       := private.lock_text(new.passport_number, v_new);
  new.known_traveler_number := private.lock_text(new.known_traveler_number, v_new);
  new.redress_number        := private.lock_text(new.redress_number, v_new);
  return new;
end $$;

do $$
declare t text;
begin
  foreach t in array array['wtn_travelers', 'wtn_saved_travelers'] loop
    execute format('alter table public.%I add column if not exists known_traveler_number text', t);
    execute format('alter table public.%I add column if not exists redress_number text', t);
    execute format('drop trigger if exists %I on public.%I', t || '_lock', t);
    execute format('create trigger %I before insert or update on public.%I for each row execute function private.lock_traveler()', t || '_lock', t);
  end loop;
end $$;

-- select=*,wtn_open_numbers gives the readable numbers with each row the person may see
create or replace function public.wtn_open_numbers(r public.wtn_travelers)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when public.wtn_is_owner(r.trip_id) then jsonb_build_object(
    'passport_number',       private.open_text(r.passport_number, r.trip_id),
    'known_traveler_number', private.open_text(r.known_traveler_number, r.trip_id),
    'redress_number',        private.open_text(r.redress_number, r.trip_id)) end;
$$;
create or replace function public.wtn_open_numbers(r public.wtn_saved_travelers)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when r.owner_id = auth.uid() and public.wtn_is_approved() then jsonb_build_object(
    'passport_number',       private.open_text(r.passport_number, r.owner_id),
    'known_traveler_number', private.open_text(r.known_traveler_number, r.owner_id),
    'redress_number',        private.open_text(r.redress_number, r.owner_id)) end;
$$;

revoke all on all functions in schema private from public, anon, authenticated;
revoke all on function public.wtn_open_numbers(public.wtn_travelers), public.wtn_open_numbers(public.wtn_saved_travelers) from public, anon;
grant execute on function public.wtn_open_numbers(public.wtn_travelers), public.wtn_open_numbers(public.wtn_saved_travelers) to authenticated;

-- What's there now
update public.wtn_travelers set passport_number = passport_number;
update public.wtn_saved_travelers set passport_number = passport_number;

commit;

notify pgrst, 'reload schema';
