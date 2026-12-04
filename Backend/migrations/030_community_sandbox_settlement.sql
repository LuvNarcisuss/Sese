-- Only newly reserved, referenced community orders can opt in to supplier sandbox fulfillment.
alter table private.diamond_intents
  add column sandbox_fulfillment boolean not null default false,
  add constraint diamond_intents_sandbox_reference check (not sandbox_fulfillment or
    (source = 'communityOrder' and nullif(btrim(order_ref), '') is not null));

create or replace function public.district_wallet_action(actor uuid, session_key uuid, body jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  w record := private.lock_diamond_wallet(actor, session_key);
  op text := body->>'action';
  i private.diamond_intents;
  ref uuid;
  price integer;
  snap jsonb;
begin
  if op = 'migrate' then
    snap := body - 'action' - 'signedTransactions';
    if w.imported_digest is not null then
      if snap <> '{"purchases":[],"unlocks":[],"districts":[]}'::jsonb and
         w.imported_digest <> sha256(convert_to(snap::text,'UTF8')) then raise exception 'migration_review'; end if;
    elsif snap = '{"purchases":[],"unlocks":[],"districts":[]}'::jsonb then
      if exists (select 1 from private.diamond_migration_reviews where member_id = actor)
        or exists (select 1 from private.diamond_legacy_approvals where member_id = actor and snapshot <> snap)
        then raise exception 'migration_review'; end if;
      if not w.migrated then w.balance := private.import_diamond_wallet(actor, snap, false); end if;
    elsif exists (select 1 from private.diamond_legacy_approvals where member_id = actor and snapshot = snap)
      or (not w.migrated and private.diamond_zero_snapshot(snap, body->'signedTransactions')) then
      w.balance := private.import_diamond_wallet(actor, snap, not w.migrated and private.diamond_zero_snapshot(snap, body->'signedTransactions'));
      delete from private.diamond_migration_reviews where member_id = actor;
    else
      insert into private.diamond_migration_reviews(member_id,snapshot,signed_transactions)
        values (actor,snap,body->'signedTransactions') on conflict(member_id) do update
        set snapshot = excluded.snapshot, signed_transactions = excluded.signed_transactions, submitted_at = now();
      return jsonb_build_object('reason','migration_review');
    end if;
  elsif op = 'intent' then
    select * into i from private.diamond_intents where id = (body->>'intentID')::uuid and member_id = actor;
    if not found then raise exception 'intent_not_found'; end if;
    return jsonb_strip_nulls(jsonb_build_object('balance',w.balance,'intentID',i.id,'orderSource',i.source,
      'catalogPack',i.product,'packQuantity',i.quantity,'installationID',i.installation,'cityEdition',i.edition,'districtOrder',i.order_ref,
      'sandboxFulfillment',nullif(i.sandbox_fulfillment,false)));
  elsif not w.migrated and not (op = 'prepare' and body->>'orderSource' = 'communityOrder') then raise exception 'wallet_migration_required';
  elsif op = 'prepare' then
    ref := (body->>'intentID')::uuid;
    if exists (select 1 from auth.users where id = ref) then raise exception 'ownership_conflict'; end if;
    if body->>'orderSource' = 'districtWallet' and private.diamond_pack(body->>'catalogPack') is null then raise exception 'invalid_request'; end if;
    insert into private.diamond_intents(id,member_id,source,product,quantity,installation,edition,order_ref,sandbox_fulfillment)
      values (ref,actor,body->>'orderSource',body->>'catalogPack',(body->>'packQuantity')::integer,
        (body->>'installationID')::uuid,body->>'cityEdition',body->>'districtOrder',
        coalesce(body->'sandboxFulfillment' = 'true'::jsonb,false)) on conflict do nothing;
    select * into i from private.diamond_intents where id = ref;
    if not found or (i.member_id,i.source,i.product,i.quantity,i.installation,i.edition,i.order_ref)
      is distinct from (actor,body->>'orderSource',body->>'catalogPack',(body->>'packQuantity')::integer,
        (body->>'installationID')::uuid,body->>'cityEdition',body->>'districtOrder') then raise exception 'ownership_conflict'; end if;
    if i.sandbox_fulfillment then return jsonb_build_object('balance',w.balance,'sandboxFulfillment',true); end if;
  elsif op = 'spend' then
    price := private.district_price(body->>'kind',body->>'id');
    if price is null then raise exception 'invalid_request'; end if;
    insert into private.diamond_spends values (actor,body->>'kind',body->>'id',price) on conflict do nothing;
    if found then
      if w.balance < price then raise exception 'insufficient_balance'; end if;
      update private.diamond_wallets set balance = balance - price where member_id = actor returning balance into w.balance;
    end if;
  elsif op is distinct from 'balance' then raise exception 'invalid_request';
  end if;
  return jsonb_build_object('balance',w.balance);
end;
$$;

-- The reservation contains the account and supplier order. Deleting the account
-- severs that link; the transaction digest still prevents another delivery.
create table private.diamond_sandbox_orders (
  transaction_digest bytea primary key check (octet_length(transaction_digest) = 32),
  intent_id uuid unique references private.diamond_intents(id) on delete set null,
  state text not null check (state in ('processing','settled','declined','reconciliation')),
  attempt uuid,
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp(),
  check ((state = 'processing') = (attempt is not null))
);
alter table private.diamond_sandbox_orders enable row level security;
revoke all on private.diamond_sandbox_orders from public, anon, authenticated, service_role;

create function private.diamond_sandbox_digest(tx_key text) returns bytea
language sql immutable strict set search_path = '' as $$
  select sha256(convert_to('Sese/Sandbox/im.seex.sao2/' || tx_key, 'UTF8'));
$$;

-- Both claim functions acquire the same account lock. A reservation belongs
-- to the first verified environment that claims it, including during outages.
create function private.prevent_sandbox_order_reuse() returns trigger
language plpgsql set search_path = '' as $$
begin
  if exists (select 1 from private.diamond_sandbox_orders where intent_id = new.intent_id) then
    raise exception 'ownership_conflict';
  end if;
  return new;
end;
$$;
create trigger diamond_production_order_environment
before insert on private.diamond_orders for each row
when (new.intent_id is not null and new.source = 'communityOrder')
execute function private.prevent_sandbox_order_reuse();

create function public.diamond_sandbox_order_claim(actor uuid, session_key uuid, body jsonb, apple_verified boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  ref uuid := (body->>'intentID')::uuid;
  tx_key text := body->>'storeTransaction';
  digest_key bytea := private.diamond_sandbox_digest(tx_key);
  original private.diamond_intents;
  previous private.diamond_sandbox_orders;
  claim_token uuid;
  purchased_at timestamptz;
begin
  perform private.lock_diamond_wallet(actor, session_key);
  if body->>'storeEnvironment' is distinct from 'Sandbox' then raise exception 'environment_mismatch'; end if;
  if body->>'bundleID' is distinct from 'im.seex.sao2' or body->>'orderSource' is distinct from 'communityOrder'
    or ref is null or tx_key is null or tx_key !~ '^[1-9][0-9]{0,19}$'
    or nullif(btrim(body->>'districtOrder'), '') is null then raise exception 'invalid_request'; end if;

  select * into original from private.diamond_intents where id = ref;
  if not found or not original.sandbox_fulfillment or
    (original.member_id,original.source,original.product,original.quantity,original.installation,original.edition,original.order_ref)
      is distinct from (actor,'communityOrder'::text,body->>'catalogPack',(body->>'packQuantity')::integer,
        (body->>'installationID')::uuid,body->>'cityEdition',body->>'districtOrder') then
    raise exception 'ownership_conflict';
  end if;
  select * into previous from private.diamond_sandbox_orders where transaction_digest = digest_key;
  if found then
    if previous.intent_id is distinct from ref then raise exception 'ownership_conflict'; end if;
    if previous.state = 'settled' then return jsonb_build_object('sandboxDelivered',true); end if;
    return jsonb_build_object('reason',case
      when previous.state = 'processing' and previous.created_at <= clock_timestamp() - interval '45 seconds' then 'reconciliation'
      when previous.state = 'declined' then 'upstream_declined' else previous.state end);
  end if;
  if exists (select 1 from private.diamond_sandbox_orders where intent_id = ref)
    or exists (select 1 from private.diamond_orders where intent_id = ref) then raise exception 'ownership_conflict'; end if;
  if apple_verified is not true then return jsonb_build_object('verify',true); end if;
  if body->>'purchaseDate' is null or body->>'purchaseDate' !~ '^[1-9][0-9]{0,15}$' then raise exception 'invalid_request'; end if;
  purchased_at := to_timestamp((body->>'purchaseDate')::double precision / 1000);
  if purchased_at < date_trunc('second',original.created_at) or purchased_at > clock_timestamp() + interval '1 minute' then
    raise exception 'ownership_conflict';
  end if;
  claim_token := gen_random_uuid();
  insert into private.diamond_sandbox_orders(transaction_digest,intent_id,state,attempt)
    values(digest_key,ref,'processing',claim_token);
  return jsonb_build_object('dispatch',claim_token);
exception when unique_violation then raise exception 'ownership_conflict';
end;
$$;

create function public.diamond_sandbox_order_finish(tx_key text, claim_token uuid, outcome text)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if outcome is null or outcome not in ('settled','declined','reconciliation') then raise exception 'invalid_request'; end if;
  -- No replacement worker is granted a dispatch on timeout. Only the original
  -- worker can report a late acknowledgement for its own attempt.
  update private.diamond_sandbox_orders
    set state = outcome, attempt = null, updated_at = clock_timestamp()
    where transaction_digest = private.diamond_sandbox_digest(tx_key) and attempt = claim_token and state = 'processing';
  if not found then raise exception 'reconciliation'; end if;
  if outcome = 'settled' then return jsonb_build_object('sandboxDelivered',true); end if;
  return jsonb_build_object('reason',case when outcome = 'declined' then 'upstream_declined' else outcome end);
end;
$$;

revoke all on function private.diamond_sandbox_digest(text), private.prevent_sandbox_order_reuse()
  from public, anon, authenticated, service_role;
revoke all on function public.diamond_sandbox_order_claim(uuid,uuid,jsonb,boolean),
  public.diamond_sandbox_order_finish(text,uuid,text) from public, anon, authenticated;
grant execute on function public.diamond_sandbox_order_claim(uuid,uuid,jsonb,boolean),
  public.diamond_sandbox_order_finish(text,uuid,text) to service_role;
