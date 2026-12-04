// Run from the repository root with PGLITE_MODULE pointing to an installed PGlite module.
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";

const { PGlite } = await import(process.env.PGLITE_MODULE || "@electric-sql/pglite");
const db = new PGlite();
const migration = name => readFileSync("Backend/migrations/" + name + ".sql", "utf8");
const actor = randomUUID(), session = randomUUID(), other = randomUUID(), otherSession = randomUUID();

async function scalar(sql, args = []) {
  return (await db.query(sql, args)).rows[0]?.result;
}
function order(reference = randomUUID()) {
  return {
    intentID: randomUUID(), installationID: randomUUID(), orderSource: "communityOrder", cityEdition: "1.1.0",
    catalogPack: "neiku_98", packQuantity: 1, districtOrder: reference,
  };
}
function purchase(intent, transaction) {
  return { ...intent, bundleID: "im.seex.sao2", storeEnvironment: "Sandbox", storeTransaction: transaction, purchaseDate: Date.now() };
}
function wallet(body, member = actor, key = session) {
  return scalar("select public.district_wallet_action($1,$2,$3) as result", [member, key, body]);
}
function prepare(intent, enabled = true, member = actor, key = session) {
  return wallet({ ...intent, action: "prepare", sandboxFulfillment: enabled }, member, key);
}
function claim(body, verified, member = actor, key = session) {
  return scalar("select public.diamond_sandbox_order_claim($1,$2,$3,$4) as result", [member, key, body, verified]);
}
function finish(tx, token, outcome) {
  return scalar("select public.diamond_sandbox_order_finish($1,$2,$3) as result", [tx, token, outcome]);
}
function production(body, transaction) {
  return scalar("select public.diamond_order_claim($1,$2,$3,true) as result",
    [actor, session, { ...body, storeEnvironment: "Production", storeTransaction: transaction }]);
}

try {
  await db.exec(`
    create role anon; create role authenticated; create role service_role;
    create schema auth; create schema private;
    create table auth.users(id uuid primary key, is_anonymous boolean, raw_app_meta_data jsonb, banned_until timestamptz);
    create table auth.sessions(id uuid primary key, user_id uuid references auth.users on delete cascade, not_after timestamptz);
    create table public.profiles(id uuid primary key references auth.users on delete cascade);
    create table private.account_photo_deletions(member_id uuid);
  `);
  const photoMigration = migration("008_private_chat_photos");
  await db.exec(photoMigration.match(/create function private\.lock_chat_photo_accounts[\s\S]+?\$\$;/)[0]);
  await db.exec(migration("028_district_wallet"));
  await db.exec(migration("029_diamond_pack_5150"));
  for (const [member, key] of [[actor, session], [other, otherSession]]) {
    await db.query("insert into auth.users values ($1,false,'{\"sign_in_method\":\"device\"}',null)", [member]);
    await db.query("insert into auth.sessions values ($1,$2,null)", [key, member]);
    await db.query("insert into public.profiles values ($1)", [member]);
  }
  const legacy = order();
  await prepare(legacy, false);
  await db.exec(migration("030_community_sandbox_settlement"));
  assert.deepEqual(await prepare(legacy), { balance: 0 });
  assert.equal((await wallet({ action: "intent", intentID: legacy.intentID })).sandboxFulfillment, undefined);
  await assert.rejects(claim(purchase(legacy,"101"),true), /ownership_conflict/);

  const current = order();
  assert.deepEqual(await prepare(current), { balance: 0, sandboxFulfillment: true });
  assert.equal((await prepare(current, false)).sandboxFulfillment, true);
  assert.equal((await wallet({ action: "intent", intentID: current.intentID })).sandboxFulfillment, true);
  const body = purchase(current,"102");
  assert.deepEqual(await claim(body, false), { verify: true });
  assert.equal(await scalar("select count(*)::int as result from private.diamond_sandbox_orders"), 0);
  for (const change of [{ catalogPack: "other" }, { districtOrder: "other" }, { installationID: randomUUID() },
    { packQuantity: 2 }, { cityEdition: "other" }, { purchaseDate: 1 }]) {
    await assert.rejects(claim({ ...body, ...change },true), /ownership_conflict/);
  }
  await assert.rejects(claim({ ...body, districtOrder: null },true), /invalid_request/);
  await assert.rejects(claim({ ...body, bundleID: "other" },true), /invalid_request/);
  await assert.rejects(claim({ ...body, storeEnvironment: "Production" },true), /environment_mismatch/);
  await assert.rejects(claim(body,true,other,otherSession), /ownership_conflict/);
  await assert.rejects(claim(body,true,actor,otherSession), /auth_required/);

  const first = await claim(body, true);
  assert.match(first.dispatch, /^[a-f0-9-]{36}$/);
  assert.deepEqual(await claim(body, true), { reason: "processing" });
  await assert.rejects(claim(purchase(current,"103"),true), /ownership_conflict/);
  await assert.rejects(production(body, "104"), /ownership_conflict/);
  await assert.rejects(finish("102", randomUUID(), "settled"), /reconciliation/);
  await db.exec("update private.diamond_sandbox_orders set created_at = now() - interval '1 minute'");
  assert.deepEqual(await claim(body, true), { reason: "reconciliation" });
  assert.deepEqual(await finish("102", first.dispatch, "settled"), { sandboxDelivered: true });
  assert.deepEqual(await claim(body, false), { sandboxDelivered: true });
  const otherOrder = order();
  await prepare(otherOrder, true, other, otherSession);
  await assert.rejects(claim(purchase(otherOrder,"102"),true,other,otherSession), /ownership_conflict/);

  for (const [transaction, state, reason] of [["105","declined","upstream_declined"], ["106","reconciliation","reconciliation"]]) {
    const next = order();
    await prepare(next);
    const receipt = purchase(next, transaction);
    const { dispatch } = await claim(receipt,true);
    assert.deepEqual(await finish(transaction,dispatch,state), { reason });
    assert.deepEqual(await claim(receipt,true), { reason });
  }
  const prodOrder = order();
  await prepare(prodOrder);
  const prodBody = purchase(prodOrder,"102");
  assert.ok((await production(prodBody,"102")).dispatch);
  await assert.rejects(claim(purchase(prodOrder,"107"),true), /ownership_conflict/);
  assert.equal(await scalar("select count(*)::int as result from private.diamond_orders"), 1);
  assert.equal(await scalar("select coalesce(sum(balance),0)::int as result from private.diamond_wallets"), 0);

  for (const role of ["anon", "authenticated"]) {
    assert.equal(await scalar("select has_function_privilege($1,'public.diamond_sandbox_order_claim(uuid,uuid,jsonb,boolean)','execute') as result", [role]), false);
    assert.equal(await scalar("select has_function_privilege($1,'public.diamond_sandbox_order_finish(text,uuid,text)','execute') as result", [role]), false);
    assert.equal(await scalar("select has_table_privilege($1,'private.diamond_sandbox_orders','select') as result", [role]), false);
  }
  await db.query("delete from auth.users where id = $1", [actor]);
  assert.equal(await scalar("select count(*)::int as result from private.diamond_sandbox_orders where intent_id is null"), 3);
  await assert.rejects(claim(purchase(otherOrder,"102"),true,other,otherSession), /ownership_conflict/);
  console.log("Sandbox order checks passed for reservation, ownership, retries, account deletion and production isolation.");
} finally { await db.close(); }
