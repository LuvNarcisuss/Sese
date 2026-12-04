-- Activate the new agreements after publishing both documents. Existing device
-- clients continue to use the independent revision they were released with.
alter table private.release_settings add column password_agreement_revision text
  check (password_agreement_revision ~ '^sha256:[0-9a-f]{64}$');

create function public.password_agreements_active(candidate_revision text) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from private.release_settings r
    where r.singleton and r.password_agreement_revision = candidate_revision);
$$;
revoke all on function public.password_agreements_active(text) from public, anon, authenticated;
grant execute on function public.password_agreements_active(text) to service_role;

-- Rate-limit account requests before inspecting registration availability.
create table private.password_account_limits (
  bucket text primary key,
  window_start timestamptz not null,
  attempts integer not null check (attempts between 1 and 120)
);
create index password_account_limits_expiry on private.password_account_limits(window_start);
revoke all on private.password_account_limits from public, anon, authenticated, service_role;

create function public.reserve_password_attempt(bucket_key text, maximum integer) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  current_window timestamptz := date_trunc('hour', statement_timestamp());
  reserved boolean;
begin
  if bucket_key is null or bucket_key !~ '^[0-9a-f]{64}$' or maximum is null or maximum not between 1 and 120 then
    return false;
  end if;
  delete from private.password_account_limits where window_start < current_window;
  insert into private.password_account_limits as q (bucket, window_start, attempts)
    values (bucket_key, current_window, 1)
    on conflict (bucket) do update set window_start = excluded.window_start,
        attempts = case when q.window_start = current_window then q.attempts + 1 else 1 end
    where q.window_start < current_window or (q.window_start = current_window and q.attempts < maximum)
    returning true into reserved;
  return coalesce(reserved, false);
end;
$$;
revoke all on function public.reserve_password_attempt(text,integer) from public, anon, authenticated;
grant execute on function public.reserve_password_attempt(text,integer) to service_role;

create function public.password_registration_available(candidate_email text) returns boolean
language sql stable security definer set search_path = '' as $$
  select not exists (select 1 from auth.users u where lower(u.email) = lower(candidate_email));
$$;
revoke all on function public.password_registration_available(text) from public, anon, authenticated;
grant execute on function public.password_registration_available(text) to service_role;

-- Keep the original owner across an email change. Checking availability before
-- an Auth Admin request alone cannot serialize an older client's in-flight insert.
create table private.device_alias_owners (
  alias text primary key check (alias ~ '^[a-f0-9]{48}@device[.]citycommunity[.]invalid$'),
  member_id uuid not null references auth.users(id) on delete cascade
);
create index device_alias_owners_member on private.device_alias_owners(member_id);
revoke all on private.device_alias_owners from public, anon, authenticated, service_role;

create function private.remember_device_alias() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into private.device_alias_owners(alias, member_id) values (new.email, new.id)
    on conflict (alias) do nothing;
  if not found and not exists (select 1 from private.device_alias_owners o
      where o.alias = new.email and o.member_id = new.id) then
    raise exception 'Device credential already assigned' using errcode = '23505';
  end if;
  return new;
end;
$$;
revoke all on function private.remember_device_alias() from public, anon, authenticated, service_role;

create trigger sese_preserve_device_alias after insert or update of email, raw_app_meta_data on auth.users
  for each row when (new.raw_app_meta_data->>'sign_in_method' = 'device'
    and new.email ~ '^[a-f0-9]{48}@device[.]citycommunity[.]invalid$')
  execute function private.remember_device_alias();
insert into private.device_alias_owners(alias, member_id)
  select u.email, u.id from auth.users u where u.raw_app_meta_data->>'sign_in_method' = 'device'
    and u.email ~ '^[a-f0-9]{48}@device[.]citycommunity[.]invalid$';

create function public.device_alias_status(candidate_alias text) returns text
language sql stable security definer set search_path = '' as $$
  select case
    when exists (select 1 from private.device_alias_owners o join auth.users u on u.id = o.member_id
      where o.alias = candidate_alias and (u.email is distinct from o.alias
        or u.raw_app_meta_data->>'sign_in_method' is distinct from 'device'))
      then 'linked'
    when exists (select 1 from auth.users u where u.email = candidate_alias)
      then 'registered'
    else 'available' end;
$$;
revoke all on function public.device_alias_status(text) from public, anon, authenticated;
grant execute on function public.device_alias_status(text) to service_role;

-- Only one request may replace a proven device credential. An abandoned Auth
-- request can be retried after its lease, while a completed link changes the
-- account method and can never acquire a second lease.
create table private.password_link_leases (
  member_id uuid primary key references auth.users on delete cascade,
  attempt_id uuid not null,
  expires_at timestamptz not null
);
revoke all on private.password_link_leases from public, anon, authenticated, service_role;

create function public.reserve_password_link(member uuid, old_alias text, attempt uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
declare reserved boolean;
begin
  perform 1 from auth.users u where u.id = member and u.email = old_alias
    and u.is_anonymous is false and u.raw_app_meta_data->>'sign_in_method' = 'device'
    and (u.banned_until is null or u.banned_until <= now()) for update;
  if not found then return false; end if;
  insert into private.password_link_leases as l values (member, attempt, now() + interval '5 minutes')
    on conflict (member_id) do update set attempt_id = excluded.attempt_id, expires_at = excluded.expires_at
    where l.expires_at <= now() returning true into reserved;
  return coalesce(reserved, false);
end;
$$;
create function public.release_password_link(member uuid, attempt uuid) returns void
language sql security definer set search_path = '' as $$
  delete from private.password_link_leases where member_id = member and attempt_id = attempt;
$$;
revoke all on function public.reserve_password_link(uuid,text,uuid),
  public.release_password_link(uuid,uuid) from public, anon, authenticated;
grant execute on function public.reserve_password_link(uuid,text,uuid),
  public.release_password_link(uuid,uuid) to service_role;

create or replace function public.bootstrap(agreement_revision text) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  member uuid := auth.uid();
  sign_in_method text;
begin
  select u.raw_app_meta_data ->> 'sign_in_method' into sign_in_method
    from auth.users u where u.id = member and u.is_anonymous is false
    and (u.banned_until is null or u.banned_until <= now());
  if sign_in_method is null or sign_in_method not in ('device', 'password') then
    raise exception 'An eligible account is required' using errcode = '42501';
  end if;

  if not exists (select 1 from private.release_settings r where r.singleton and
      (r.password_agreement_revision = $1 or (sign_in_method = 'device' and r.agreement_revision = $1))) then
    raise exception 'Current agreements are required';
  end if;
  insert into public.profiles(id) values (member) on conflict do nothing;
  insert into public.consents(member_id, revision) values (member, agreement_revision)
    on conflict (member_id, revision) do nothing;
  return jsonb_build_object('code', 0, 'message', 'ok', 'data', '{}'::jsonb);
end;
$$;

create or replace function private.lock_diamond_wallet(actor uuid, session_key uuid) returns private.diamond_wallets
language plpgsql set search_path = '' as $$
declare w private.diamond_wallets;
begin
  perform private.lock_chat_photo_accounts(actor, actor);
  if not exists (select 1 from auth.sessions s join auth.users u on u.id = s.user_id
    join public.profiles p on p.id = u.id where s.id = session_key and u.id = actor
      and (s.not_after is null or s.not_after > now())
      and u.is_anonymous is false and u.raw_app_meta_data->>'sign_in_method' in ('device', 'password')
      and (u.banned_until is null or u.banned_until <= now()))
    or exists (select 1 from private.account_photo_deletions where member_id = actor) then
    raise exception 'auth_required' using errcode = '42501';
  end if;
  insert into private.diamond_wallets(member_id) values (actor) on conflict do nothing;
  select * into strict w from private.diamond_wallets where member_id = actor for update;
  return w;
end;
$$;

notify pgrst, 'reload schema';
