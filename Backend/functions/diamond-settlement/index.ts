import { fail, jws, purchaseContext, remoteJSON, rpc, tx, uuid, walletEndpoint } from "../_shared/district-api.ts";
import type { Fields } from "../_shared/district-api.ts";
import { bundle, receiptData, receiptPurchase, verifyAppReceipt } from "../_shared/store-receipts.ts";
import { lookupReceiptPurchase, productionVerifier, verifyPurchase } from "../_shared/apple-transactions.ts";

const confirmURL = "https://sese.huisgdd.top/community/wallet/confirm-order";

function settlementResult(data: Fields, sandbox: boolean) {
  if (!sandbox) return data;
  if (data.sandboxDelivered !== true) fail("reconciliation");
  return { sandboxDelivered: true };
}

Deno.serve(walletEndpoint(async (member, input) => {
  const context = purchaseContext(input);
  const environment = input.storeEnvironment;
  const sandbox = environment === "Sandbox";
  if (!sandbox && environment !== "Production") fail("environment_mismatch");
  if (sandbox && (input.sandboxFulfillment !== true || input.bundleID !== "im.seex.sao2" ||
      context.orderSource !== "communityOrder" || !context.districtOrder ||
      input.signedTransaction !== undefined || input.signedAppTransaction !== undefined)) fail("environment_mismatch");
  const transaction = tx(input.storeTransaction);
  const receipt = receiptData(input.storeReceipt);
  const claim = { ...context, storeTransaction: transaction, storeEnvironment: environment,
    ...(sandbox ? { bundleID: input.bundleID } : {}) };
  const claimRPC = sandbox ? "diamond_sandbox_order_claim" : "diamond_order_claim";
  const existing = await rpc(claimRPC, { ...member, body: claim, apple_verified: false });
  if (existing.verify !== true) return settlementResult(existing, sandbox);
  let evidence;
  const token = (context.intentID ?? member.actor) as string;
  if (input.signedTransaction !== undefined) {
    const verifier = await productionVerifier(input.signedAppTransaction, input.signedTransaction);
    evidence = await verifyPurchase(verifier, jws(input.signedTransaction), transaction, context.catalogPack as string, token);
  } else {
    const app = await verifyAppReceipt(receipt, bundle(input.bundleID));
    if (app.environment !== environment) fail("environment_mismatch");
    // A record that can only release the StoreKit queue cannot fund a supplier order.
    evidence = await receiptPurchase(app, transaction, context.catalogPack as string, lookupReceiptPurchase);
    if (evidence.accountToken !== token) fail("ownership_conflict");
  }
  if (evidence.quantity !== context.packQuantity) fail("ownership_conflict");
  const result = await rpc(claimRPC, { ...member, body: { ...claim, purchaseDate: evidence.purchaseDate }, apple_verified: true });
  if (!("dispatch" in result)) return settlementResult(result, sandbox);
  if (context.orderSource !== "communityOrder") fail("reconciliation");
  const claimToken = uuid(result.dispatch);

  // No retry here. The original service owns assignment of this order to the
  // device and any external credit. An ambiguous response needs reconciliation.
  let outcome = "reconciliation";
  try {
    const response = await fetch(confirmURL, {
      method: "POST", headers: { "Content-Type": "application/json" }, redirect: "error",
      body: JSON.stringify({ cityEdition: context.cityEdition, installationID: context.installationID,
        storeTransaction: transaction, storeReceipt: receipt, ...(typeof context.districtOrder === "string" ? { districtOrder: context.districtOrder } : {}) }),
      signal: AbortSignal.timeout(9000),
    });
    if (response.ok) {
      const reply = await remoteJSON(response, 16384);
      if (typeof reply.code === "number" && Number.isSafeInteger(reply.code)) {
        outcome = reply.code === 0 ? "settled" : "declined";
      }
    }
  } catch { /* Preserve the original transaction for operator reconciliation. */ }
  const finished = await rpc(sandbox ? "diamond_sandbox_order_finish" : "diamond_order_finish",
    { tx_key: transaction, claim_token: claimToken, outcome });
  return settlementResult(finished, sandbox);
}, input => input.storeEnvironment !== "Sandbox"));
