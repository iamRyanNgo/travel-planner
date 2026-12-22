-- WhereToNext — retired. Do not run.
--
-- This used to rebuild every access rule. Its rules are older than the security
-- fixes in v12, v17 and v18: running it again let anyone signed in add themselves
-- to any trip and read everyone's name and email.
--
-- To put the access rules right, run migration_v18.sql instead. It is safe to run
-- as often as you like.

do $$ begin
  raise exception 'Nothing was changed. This file is retired: run migration_v18.sql instead.';
end $$;
