-- ============================================================
-- WhereToNext v19: lock what an old copy of Mainframe left behind.
--
-- Before Mainframe had a project of its own, its tables were made in
-- this one. They are empty (one old profile and space aside), and
-- nothing in the travel site uses them, but their rules were the loose
-- ones. This takes everyone's access away. It deletes nothing, and the
-- travel site's own tables are not touched.
--
-- Run in the Supabase SQL Editor of the WhereToNext project.
-- Safe to run again. Each step is skipped if the thing isn't there.
-- ============================================================

begin;

do $$
declare x text;
begin
  foreach x in array array['profiles','spaces','space_members','invites','tasks','checklists','checklist_items','day_templates'] loop
    if to_regclass('public.' || x) is not null then
      execute format('revoke all on table public.%I from anon, authenticated', x);
    end if;
  end loop;

  foreach x in array array['approve_user(uuid)','revoke_user(uuid)','set_admin(uuid,boolean)','set_approved(uuid,boolean)',
                           'is_admin()','is_space_member(uuid)','shares_space(uuid)','handle_new_user()','touch_updated_at()'] loop
    if to_regprocedure('public.' || x) is not null then
      execute format('revoke all on function public.%s from public, anon, authenticated', x);
    end if;
  end loop;

  if to_regprocedure('public.touch_updated_at()') is not null then
    alter function public.touch_updated_at() set search_path = '';
  end if;
end $$;

-- Its bucket for background pictures is empty; anyone signed in could fill it.
drop policy if exists "space bg read" on storage.objects;
drop policy if exists "space bg upload" on storage.objects;
drop policy if exists "space bg replace" on storage.objects;
drop policy if exists "space bg delete" on storage.objects;

-- Tables and functions made from now on start out closed to visitors.
alter default privileges in schema public revoke all on tables from anon;
alter default privileges in schema public revoke execute on functions from anon;
alter default privileges revoke execute on functions from public;

commit;

select 'v19 is in place' as result;
