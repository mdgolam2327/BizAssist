alter table public.profiles add column if not exists phone text;

create or replace function public.handle_new_auth_user() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles(id,full_name,phone)
  values(
    new.id,
    nullif(trim(new.raw_user_meta_data->>'full_name'),''),
    nullif(trim(new.raw_user_meta_data->>'phone'),'')
  )
  on conflict (id) do update set
    full_name=coalesce(public.profiles.full_name,excluded.full_name),
    phone=coalesce(public.profiles.phone,excluded.phone),
    updated_at=now();
  return new;
end $$;
