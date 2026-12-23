-- WhereToNext — v22 migration: backups
-- Run in: Supabase Dashboard → SQL Editor, after v21 (safe to re-run; it only adds)
--
-- Once a day Mainframe asks the sealing function in this project for a copy of
-- everything. The function lives in the life-dashboard repo, supabase/functions/backup,
-- and is the only one that may call what's below. The copy is sealed before it leaves.

begin;

-- Every row of every table, so a new table is never forgotten. 
create or replace function public.backup_dump()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare t text; r jsonb; o jsonb := '{}';
begin
  for t in select c.relname from pg_catalog.pg_class c
           where c.relnamespace = 'public'::regnamespace and c.relkind = 'r' order by 1 loop
    execute format('select jsonb_agg(to_jsonb(x)) from public.%I x', t) into r;
    if r is not null then o := o || jsonb_build_object(t, r); end if;
  end loop;
  -- The copy is sealed as a whole, and the key for these stays behind in this project, so they go in readable
  if o ? 'wtn_travelers' then
    o := o || jsonb_build_object('wtn_travelers', (select jsonb_agg(to_jsonb(x) || jsonb_build_object(
      'passport_number', private.open_text(x.passport_number, x.trip_id), 'known_traveler_number', private.open_text(x.known_traveler_number, x.trip_id),
      'redress_number', private.open_text(x.redress_number, x.trip_id))) from public.wtn_travelers x));
  end if;
  if o ? 'wtn_saved_travelers' then
    o := o || jsonb_build_object('wtn_saved_travelers', (select jsonb_agg(to_jsonb(x) || jsonb_build_object(
      'passport_number', private.open_text(x.passport_number, x.owner_id), 'known_traveler_number', private.open_text(x.known_traveler_number, x.owner_id),
      'redress_number', private.open_text(x.redress_number, x.owner_id))) from public.wtn_saved_travelers x));
  end if;
  return jsonb_build_object('v', 1, 'at', now(), 'tables', o,
    'people', (select jsonb_agg(jsonb_build_object('id', u.id, 'email', u.email, 'created_at', u.created_at, 'meta', u.raw_user_meta_data, 'app', u.raw_app_meta_data)) from auth.users u),
    'files', coalesce((select jsonb_agg(public.backup_file(f.id)) from storage.objects f
      where to_jsonb(f) ->> 'archived_at' is null and to_jsonb(f) ->> 'is_delete_marker' is distinct from 'true'), '[]'));
end $$;

-- `v` changes when the file does. `id` and `v` are all that's ever said about a file outside the seal.
create or replace function public.backup_file(p_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', f.id, 'v', md5(coalesce(f.version, '') || coalesce(f.updated_at::text, '')), 'bucket', f.bucket_id, 'name', f.name,
    'size', f.metadata ->> 'size', 'type', f.metadata ->> 'mimetype')
  from storage.objects f where f.id = p_id;
$$;

-- Only the function that seals it may ask. Nobody who signs in can, admins included.
revoke all on function public.backup_dump(), public.backup_file(uuid) from public, anon, authenticated;
grant execute on function public.backup_dump(), public.backup_file(uuid) to service_role;

commit;

notify pgrst, 'reload schema';
