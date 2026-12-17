-- ETOILE — 0008: every auth user gets a profile row.
-- Without this, creating a user in Authentication leaves no row in public.users,
-- and linking a rep to that user fails on the foreign key.

create or replace function app.handle_new_auth_user() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  insert into public.users (id, email, display_name, role)
  values (new.id, new.email,
          coalesce(new.raw_user_meta_data ->> 'full_name', split_part(new.email, '@', 1)),
          coalesce((new.raw_app_meta_data ->> 'role')::app_role, 'rep'))
  on conflict (id) do nothing;
  return new;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function app.handle_new_auth_user();

-- one-time backfill for users created before the trigger existed
insert into public.users (id, email, display_name, role)
select u.id, u.email,
       coalesce(u.raw_user_meta_data ->> 'full_name', split_part(u.email, '@', 1)),
       'rep'::app_role
  from auth.users u
 where not exists (select 1 from public.users p where p.id = u.id);
