import assert from "node:assert/strict";
import { registerHooks } from "node:module";

// Network requests and the Apple Server API are replaced before either Edge Function loads.
const appleModule = "data:text/javascript," + encodeURIComponent(`
  export const Environment = { PRODUCTION: "Production", SANDBOX: "Sandbox" };
  export class AppStoreServerAPIClient { async getTransactionInfo() { return { signedTransactionInfo: "fixture" }; } }
  export class SignedDataVerifier {
    async verifyAndDecodeAppTransaction() { return globalThis.appleAppFixture; }
    async verifyAndDecodeTransaction() { return globalThis.appleSignedFixture; }
  }
`);
registerHooks({
  resolve(id, context, next) {
    if (id === "npm:@apple/app-store-server-library@3.1.0") return { url: appleModule, shortCircuit: true };
    return next(id, context);
  },
});
const project = "https://ujclifehtfrxtrijlaia.supabase.co";
const current = "im.seex.sao2", prior = "com.sese.citycommunit";
const member = "20000000-0000-4000-8000-000000000010", session = "20000000-0000-4000-8000-000000000011";
const intent = "20000000-0000-4000-8000-000000000012", installation = "20000000-0000-4000-8000-000000000013";
const transaction = "90071992547409931", pack = "mdlygzxdpozvvlbw", timestamp = 1700000000000;
const proof = { bundleID: current, storeReceipt: "YWJj", storeTransaction: transaction, catalogPack: pack, packQuantity: 1, intentID: intent };
const row = { transaction_id: transaction, original_transaction_id: transaction, purchase_date_ms: String(timestamp),
  quantity: "1", product_id: pack, app_account_token: intent.toUpperCase() };
const env = { SUPABASE_URL: project, SUPABASE_ANON_KEY: "fixture", SUPABASE_SERVICE_ROLE_KEY: "fixture" };
let handler;
globalThis.Deno = { env: { get: key => env[key] }, serve: fn => { handler = fn; } };
await import("../functions/district-wallet/index.ts");
const wallet = handler;
await import("../functions/diamond-settlement/index.ts");
const settle = handler;

const authorization = "Bearer a." + Buffer.from(JSON.stringify({ role: "authenticated", sub: member,
  session_id: session })).toString("base64url") + ".c";
const context = { ...proof, orderSource: "communityOrder", installationID: installation, cityEdition: "1.0",
  districtOrder: "order-1", storeEnvironment: "Production" };
function appleReceipt(environment = "Production", rows = [row], bundle = current) {
  return { status: 0, environment, receipt: { bundle_id: bundle, app_item_id: 1234567, in_app: rows } };
}
function runSetup({ apple = appleReceipt(), sandbox, intentFound = true, acknowledged = false, reservationPack = pack } = {}) {
  const events = [], bodies = [];
  globalThis.fetch = async (url, init) => {
    assert.equal(init.redirect, "error");
    const path = new URL(url).pathname;
    if (url === project + "/auth/v1/user") {
      events.push("auth");
      return Response.json({ id: member, app_metadata: { sign_in_method: "device" }, is_anonymous: false });
    }
    if (url === "https://buy.itunes.apple.com/verifyReceipt" || url === "https://sandbox.itunes.apple.com/verifyReceipt") {
      const production = url.includes("//buy.");
      events.push(production ? "production" : "sandbox");
      assert.deepEqual(JSON.parse(init.body), { "receipt-data": proof.storeReceipt });
      assert.deepEqual(init.headers, { "Content-Type": "application/json" });
      return Response.json(production ? apple : sandbox);
    }
    const body = JSON.parse(init.body);
    bodies.push(body);
    if (url === project + "/rest/v1/rpc/district_wallet_action") {
      assert.equal(body.actor, member);
      events.push(body.body.action);
      if (body.body.action === "intent") {
        assert.equal(body.body.intentID, intent);
        return intentFound
          ? Response.json({ balance: 0, intentID: intent, catalogPack: reservationPack, packQuantity: 1 })
          : Response.json({ message: "intent_not_found" }, { status: 400 });
      }
      assert.equal(body.body.action, "migrate");
      return Response.json({ balance: 0 });
    }
    if (url === project + "/rest/v1/rpc/diamond_order_claim") {
      events.push(body.apple_verified ? "claim" : "check");
      assert.equal(body.actor, member);
      if (!body.apple_verified) return Response.json(acknowledged ? { balance: 0 } : { verify: true });
      assert.equal(body.body.purchaseDate, timestamp);
      return Response.json(body.body.orderSource === "districtWallet" ? { balance: 2450 } : { dispatch: installation });
    }
    if (url === "https://sese.huisgdd.top/community/wallet/confirm-order") {
      events.push("supplier");
      assert.deepEqual(body, { cityEdition: "1.0", installationID: installation, storeTransaction: transaction,
        storeReceipt: proof.storeReceipt, districtOrder: "order-1" });
      return Response.json({ code: 0 });
    }
    assert.equal(path, "/rest/v1/rpc/diamond_order_finish");
    assert.equal(url, project + path);
    events.push("finish");
    assert.deepEqual(body, { tx_key: transaction, claim_token: installation, outcome: "settled" });
    return Response.json({ balance: 0 });
  };
  return { events, bodies };
}
async function run(handler, body, authorized = true) {
  const response = await handler(new Request("https://edge.invalid", {
    method: "POST", headers: { "Content-Type": "application/json", ...(authorized ? { Authorization: authorization } : {}) },
    body: JSON.stringify(body),
  }));
  return response.json();
}
const verify = overrides => run(wallet, { action: "verifyReceipt", ...proof, ...overrides });
const evidence = { storeEnvironment: "Production", bundleID: current, storeTransaction: transaction, catalogPack: pack,
  packQuantity: 1, purchaseDate: timestamp, appAccountToken: intent };
let fixture = runSetup();
assert.deepEqual((await verify({})).data, evidence);
assert.deepEqual(fixture.events, ["auth", "production", "intent"]);
runSetup({ apple: appleReceipt("Production", [row], prior) });
assert.equal((await verify({ bundleID: prior })).data.bundleID, prior);

fixture = runSetup({ apple: { status: 21007 }, sandbox: appleReceipt("Sandbox"), intentFound: false });
assert.deepEqual((await verify({})).data, { ...evidence, storeEnvironment: "Sandbox" });
assert.deepEqual(fixture.events, ["auth", "production", "sandbox", "intent"]);
assert.equal((await verify({ intentID: undefined })).reason, "intent_not_found");
runSetup({ intentFound: false });
assert.equal((await verify({})).reason, "intent_not_found");
runSetup({ reservationPack: "different-pack" });
assert.equal((await verify({})).reason, "ownership_conflict");
runSetup();
assert.equal((await verify({ intentID: member })).reason, "ownership_conflict");
assert.equal((await verify({ packQuantity: 2 })).reason, "ownership_conflict");
assert.equal((await verify({ bundleID: prior })).reason, "ownership_conflict");
assert.equal((await verify({ bundleID: "example.invalid" })).reason, "invalid_request");
assert.equal((await verify({ storeReceipt: "--" })).reason, "invalid_request");
fixture = runSetup();
assert.equal((await run(wallet, { action: "verifyReceipt", ...proof }, false)).reason, "auth_required");
assert.deepEqual(fixture.events, []);

for (const [apple, reason] of [
  [{ status: 21003 }, "transaction_review"], [{ status: 21005 }, "service_unavailable"],
  [appleReceipt("Sandbox"), "transaction_review"], [appleReceipt("Production", []), "receipt_missing_transaction"],
  [appleReceipt("Production", [row, row]), "transaction_review"],
  [appleReceipt("Production", [{ ...row, quantity: "0" }]), "transaction_review"],
  [appleReceipt("Production", [{ ...row, cancellation_reason: "0" }]), "transaction_review"],
  [appleReceipt("Production", [{ ...row, original_transaction_id: "112" }]), "transaction_review"],
  [appleReceipt("Production", [{ ...row, in_app_ownership_type: "FAMILY_SHARED" }]), "transaction_review"],
  [{ ...appleReceipt(), latest_receipt_info: [{ ...row, app_account_token: member }] }, "ownership_conflict"],
  [appleReceipt("Production", [{ ...row, app_account_token: undefined }]), "transaction_review"],
]) {
  fixture = runSetup({ apple });
  assert.equal((await verify({})).reason, reason);
  assert.deepEqual(fixture.events, ["auth", "production"]);
}
env.SESE_SAO2_APP_APPLE_ID = "999";
runSetup();
assert.equal((await verify({})).reason, "ownership_conflict");
delete env.SESE_SAO2_APP_APPLE_ID;

const receiptWithoutToken = appleReceipt("Production", [{ ...row, app_account_token: undefined }]);
runSetup({ apple: { ...receiptWithoutToken, latest_receipt_info: [row] } });
assert.deepEqual((await verify({})).data, evidence);
Object.assign(env, { SESE_STORE_KEY_ID: "fixture", SESE_STORE_ISSUER_ID: "fixture", SESE_STORE_SIGNING_KEY: "fixture" });
runSetup({ apple: receiptWithoutToken });
globalThis.appleSignedFixture = { bundleId: current, environment: "Production", transactionId: transaction, productId: pack,
  type: "Consumable", inAppOwnershipType: "PURCHASED", appAccountToken: intent, quantity: 1, purchaseDate: timestamp };
assert.deepEqual((await verify({})).data, evidence);
for (const fields of [{ productId: "other" }, { quantity: 2 }, { bundleId: prior }, { environment: "Sandbox" },
  { appAccountToken: member }, { type: "Non-Consumable" }, { revocationDate: timestamp }, { purchaseDate: timestamp - 1000 }]) {
  const original = globalThis.appleSignedFixture;
  globalThis.appleSignedFixture = { ...original, ...fields };
  assert.notEqual((await verify({})).code, 0);
  globalThis.appleSignedFixture = original;
}
delete env.SESE_STORE_SIGNING_KEY;
runSetup({ apple: appleReceipt("Production", [{ ...row, product_id: "new.sku" }]) });
assert.equal((await verify({ catalogPack: "new.sku" })).reason, "transaction_review");

fixture = runSetup();
assert.equal((await run(settle, context)).code, 0);
assert.deepEqual(fixture.events, ["auth", "check", "production", "claim", "supplier", "finish"]);
fixture = runSetup({ acknowledged: true });
assert.equal((await run(settle, context)).code, 0);
assert.deepEqual(fixture.events, ["auth", "check"]);
// An already frozen order from the previous client still carries its original signed transaction.
const oldSignature = "a." + Buffer.from(JSON.stringify({ bundleId: prior })).toString("base64url") + ".c";
const oldAppSignature = "a." + Buffer.from(JSON.stringify({ bundleId: prior, appAppleId: 1234567 })).toString("base64url") + ".c";
globalThis.appleAppFixture = { appAppleId: 1234567, bundleId: prior, receiptType: "Production" };
globalThis.appleSignedFixture = { ...globalThis.appleSignedFixture, bundleId: prior };
const frozen = { ...context, bundleID: undefined, signedTransaction: oldSignature, signedAppTransaction: oldAppSignature };
fixture = runSetup();
assert.equal((await run(settle, frozen)).code, 0);
assert.deepEqual(fixture.events, ["auth", "check", "claim", "supplier", "finish"]);
globalThis.appleSignedFixture = { ...globalThis.appleSignedFixture, revocationDate: timestamp };
fixture = runSetup();
assert.equal((await run(settle, frozen)).reason, "transaction_review");
assert.deepEqual(fixture.events, ["auth", "check"]);
fixture = runSetup();
assert.equal((await run(settle, { ...context, orderSource: "districtWallet", districtOrder: undefined })).data.balance, 2450);
assert.deepEqual(fixture.events, ["auth", "check", "production", "claim"]);
for (const [setup, fields, reason] of [
  [{ apple: { status: 21007 }, sandbox: appleReceipt("Sandbox") }, {}, "environment_mismatch"],
  [{ apple: appleReceipt("Production", []) }, {}, "receipt_missing_transaction"],
  [{ apple: appleReceipt("Production", [{ ...row, app_account_token: member }]) }, {}, "ownership_conflict"],
  [{}, { storeEnvironment: "Sandbox" }, "environment_mismatch"], [{}, { packQuantity: 2 }, "ownership_conflict"],
]) {
  fixture = runSetup(setup);
  assert.equal((await run(settle, { ...context, ...fields })).reason, reason);
  assert.ok(!fixture.events.some(event => ["claim", "supplier", "finish"].includes(event)));
}

const historical = { action: "migrate", storeReceipt: proof.storeReceipt, bundleID: current,
  purchases: [{ transactionID: transaction, productID: pack, diamonds: 2450 }], districts: [], unlocks: [] };
for (const [setup, quantities] of [
  [{ apple: appleReceipt("Production", [{ ...row, app_account_token: member }]) }, { [transaction]: 1 }],
  [{}, {}], [{ apple: appleReceipt("Production", []) }, {}],
  [{ apple: { status: 21007 }, sandbox: appleReceipt("Sandbox", [{ ...row, app_account_token: member }]) }, {}],
]) {
  fixture = runSetup(setup);
  assert.equal((await run(wallet, historical)).code, 0);
  assert.deepEqual(fixture.bodies.at(-1).body.signedTransactions, quantities);
  assert.deepEqual(fixture.bodies.at(-1).body.purchases, historical.purchases);
}
fixture = runSetup({ apple: { status: 21005 } });
assert.equal((await run(wallet, historical)).reason, "service_unavailable");
assert.ok(!fixture.events.includes("migrate"));
console.log("StoreKit receipt fixtures passed for verification, environment isolation, ownership, settlement and historical wallets.");
