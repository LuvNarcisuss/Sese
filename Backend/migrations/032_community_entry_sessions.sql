create table private.native_entry_sessions (
  session_id uuid primary key references auth.sessions(id) on delete cascade
);
alter table private.native_entry_sessions enable row level security;
revoke all on private.native_entry_sessions from public, anon, authenticated, service_role;

create view private.eligible_native_entry_sessions as
select s.id as session_id, u.id as member_id
from auth.sessions s
join auth.users u on u.id = s.user_id
where lower(u.email) = 'welcomesese@gmail.com'
  and u.email_confirmed_at is not null
  and u.is_anonymous is false
  and u.raw_app_meta_data ->> 'sign_in_method' = 'password'
  and (u.banned_until is null or u.banned_until <= now())
  and (s.not_after is null or s.not_after > now());
revoke all on private.eligible_native_entry_sessions from public, anon, authenticated, service_role;

-- Preserve sessions already issued to the existing password member at rollout.
insert into private.native_entry_sessions(session_id)
select session_id from private.eligible_native_entry_sessions;

create function public.record_native_password_session(member uuid, granted_session uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not exists (
    select 1 from private.eligible_native_entry_sessions s
    where s.session_id = granted_session and s.member_id = member
  ) then
    raise exception 'Ineligible session' using errcode = '42501';
  end if;
  insert into private.native_entry_sessions(session_id) values (granted_session)
  on conflict (session_id) do nothing;
end;
$$;
revoke all on function public.record_native_password_session(uuid,uuid) from public, anon, authenticated;
grant execute on function public.record_native_password_session(uuid,uuid) to service_role;

create function public.bootstrap_community_entry(agreement_revision text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  member uuid := auth.uid();
  current_session_id uuid := (auth.jwt() ->> 'session_id')::uuid;
begin
  if not exists (
    select 1 from auth.sessions s where s.id = current_session_id and s.user_id = member
      and (s.not_after is null or s.not_after > now())
  ) then
    raise exception 'An active session is required' using errcode = '42501';
  end if;
  perform public.bootstrap(agreement_revision);
  return exists (
    select 1 from private.native_entry_sessions n
    join private.eligible_native_entry_sessions s on s.session_id = n.session_id
    where n.session_id = current_session_id and s.member_id = member
  );
end;
$$;
revoke all on function public.bootstrap_community_entry(text) from public, anon, service_role;
grant execute on function public.bootstrap_community_entry(text) to authenticated;

notify pgrst, 'reload schema';
