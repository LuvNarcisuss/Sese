import { fail, jws, obj, product, purchaseContext, rejectReceipt, rpc, tx, uuid, WalletFailure, walletEndpoint } from "../_shared/district-api.ts";
import type { Fields, Identity } from "../_shared/district-api.ts";
import { lookupReceiptPurchase, productionVerifier, verifyPurchase } from "../_shared/apple-transactions.ts";
import { bundle, receiptData, receiptPurchase, verifyAppReceipt } from "../_shared/store-receipts.ts";
import type { AppReceipt } from "../_shared/store-receipts.ts";

function amount(value: unknown): number {
  if (typeof value !== "number" || !Number.isSafeInteger(value) || value <= 0 || value > 637000) fail();
  return value;
}
function list(value: unknown): Fields[] {
  if (!Array.isArray(value) || value.length > 25000) fail();
  return value.map(obj);
}
function districtID(kind: unknown, value: unknown): string {
  if (kind === "build") return uuid(value);
  if (kind === "unlock" && typeof value === "string" &&
      ["district-sahara", "district-tundra", "district-rainforest"].includes(value)) return value;
  return fail();
}
function sortedUnique<T>(rows: T[], key: (row: T) => string) {
  rows.sort((a, b) => key(a) < key(b) ? -1 : key(a) > key(b) ? 1 : 0);
  if (rows.some((row, index) => index > 0 && key(row) === key(rows[index - 1]))) fail();
  return rows;
}
async function legacyWallet(member: Identity, input: Fields) {
  const signedTransactions: Record<string, number> = {};
  const purchases = list(input.purchases);
  let verifier: Awaited<ReturnType<typeof productionVerifier>> | undefined;
  const firstSigned = purchases.find((row) => row.signedTransaction !== undefined);
  if (firstSigned) {
    try { verifier = await productionVerifier(input.signedAppTransaction, firstSigned.signedTransaction); }
    catch { /* Preserve the snapshot for review when app identity cannot be verified. */ }
  }
  let app: AppReceipt | undefined;
  if (purchases.length && input.storeReceipt !== undefined) {
    const receipt = receiptData(input.storeReceipt), bundleID = bundle(input.bundleID);
    try {
      const verified = await verifyAppReceipt(receipt, bundleID);
      if (verified.environment === "Production") app = verified;
    } catch (error) {
      if (!(error instanceof WalletFailure) || error.message === "service_unavailable") throw error;
    }
  }
  const records = [];
  for (const purchase of purchases) {
    const transactionID = tx(purchase.transactionID), productID = product(purchase.productID);
    records.push({ transactionID, productID, diamonds: amount(purchase.diamonds) });
    if (verifier && purchase.signedTransaction !== undefined) {
      try {
        const evidence = await verifyPurchase(verifier, jws(purchase.signedTransaction),
          transactionID, productID, member.actor);
        signedTransactions[transactionID] = evidence.quantity;
      } catch { /* Missing or invalid historical evidence never authorizes wallet credit. */ }
    }
    if (app && signedTransactions[transactionID] === undefined) {
      try {
        const evidence = await receiptPurchase(app, transactionID, productID, lookupReceiptPurchase);
        if (evidence.accountToken === member.actor) signedTransactions[transactionID] = evidence.quantity;
      } catch (error) {
        if (!(error instanceof WalletFailure) || error.message === "service_unavailable") throw error;
        // Preserve rows with incomplete historical evidence for reconciliation.
      }
    }
  }
  const spends = (field: string, kind: string) => sortedUnique(list(input[field]).map((row) => ({
    id: districtID(kind, row.id), diamonds: amount(row.diamonds),
  })), (row) => row.id);
  return {
    action: "migrate", purchases: sortedUnique(records, (row) => row.transactionID),
    unlocks: spends("unlocks","unlock"), districts: spends("districts","build"), signedTransactions,
  };
}

function logSandboxVerification(outcome: "queue_only" | "matching_hint" | "different_hint" | "no_hint") {
  console.info(JSON.stringify({ event: "wallet_sandbox_receipt_verified", outcome }));
}

let loggedSandboxLookup = false;

async function verifyReceipt(member: Identity, input: Fields) {
  const transaction = tx(input.storeTransaction), productID = product(input.catalogPack);
  const quantity = input.packQuantity;
  if (typeof quantity !== "number" || !Number.isInteger(quantity) || quantity < 1 || quantity > 10) fail();
  const hint = input.intentID === undefined ? undefined : uuid(input.intentID);
  const app = await verifyAppReceipt(receiptData(input.storeReceipt), bundle(input.bundleID));
  const recoveringSandbox = input.sandboxQueueRecovery === true && app.environment === "Sandbox";
  const purchase = await receiptPurchase(app, transaction, productID, lookupReceiptPurchase, recoveringSandbox);
  if (purchase.quantity !== quantity) rejectReceipt("ownership_conflict", "transaction_quantity");
  const details = { storeEnvironment: app.environment, bundleID: app.bundleID, storeTransaction: transaction,
    catalogPack: productID, packQuantity: purchase.quantity, purchaseDate: purchase.purchaseDate };
  const token = purchase.accountToken;
  if (!token) {
    if (!recoveringSandbox) rejectReceipt("transaction_review", "account_token");
    logSandboxVerification("queue_only");
    return { ...details, sandboxQueueOnly: true };
  }
  if (hint && hint !== token && !recoveringSandbox) rejectReceipt("ownership_conflict", "account_token");
  if (token !== member.actor) {
    try {
      const reservation = await rpc("district_wallet_action", { ...member, body: { action: "intent", intentID: token } });
      if (reservation.intentID !== token || reservation.catalogPack !== productID || reservation.packQuantity !== quantity) {
        rejectReceipt("ownership_conflict", "reservation");
      }
    } catch (error) {
      // Earlier sandbox orders only have the UUID persisted on the purchasing device.
      if (!(error instanceof WalletFailure) || error.message !== "intent_not_found") throw error;
      if (recoveringSandbox || app.environment !== "Sandbox" || hint !== token) rejectReceipt("intent_not_found", "reservation");
    }
  }
  if (recoveringSandbox) {
    const outcome = hint === undefined ? "no_hint" : hint === token ? "matching_hint" : "different_hint";
    logSandboxVerification(outcome);
  }
  return { ...details, appAccountToken: token };
}

Deno.serve(walletEndpoint(async (member, input) => {
  let body: Fields;
  switch (input.action) {
    case "verifyReceipt": return verifyReceipt(member, input);
    case "migrate": body = await legacyWallet(member, input); break;
    case "balance": body = { action: "balance" }; break;
    case "intent": body = { action: "intent", intentID: uuid(input.intentID) }; break;
    case "prepare": {
      body = { action: "prepare", ...purchaseContext(input, true) };
      if (input.sandboxFulfillment === true) {
        if (body.orderSource !== "communityOrder" || !body.districtOrder) fail();
        body.sandboxFulfillment = true;
      }
      break;
    }
    case "spend": body = { action: "spend", kind: input.kind, id: districtID(input.kind, input.id) }; break;
    default: return fail();
  }
  const data = await rpc("district_wallet_action", { ...member, body });
  if (!loggedSandboxLookup && body.action === "prepare" && data.sandboxFulfillment === true) {
    const configured = ["SESE_STORE_ISSUER_ID", "SESE_STORE_KEY_ID", "SESE_STORE_SIGNING_KEY"].every(key => !!Deno.env.get(key));
    console.info(JSON.stringify({ event: "wallet_sandbox_binding_lookup", configured }));
    loggedSandboxLookup = true;
  }
  return data;
}, input => input.action !== "verifyReceipt"));
