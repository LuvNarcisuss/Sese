import { AppStoreServerAPIClient, Environment, SignedDataVerifier } from "npm:@apple/app-store-server-library@3.1.0";
import { Buffer } from "node:buffer";
import type { AppReceipt, ReceiptPurchase } from "./store-receipts.ts";
import { receiptAccountToken } from "./store-receipts.ts";
import { fail, jws, obj, rejectReceipt } from "./district-api.ts";

const currentBundle = "im.seex.sao2";
const previousBundle = "com.sese.citycommunit";
// Apple PKI, Apple Root CA - G3. SHA-256 63343abfb89a6a03ebb57e9b3f5fa7be7c4f5c756f3017b3a8c488c3653e9179.
const appleRoot = Buffer.from("MIICQzCCAcmgAwIBAgIILcX8iNLFS5UwCgYIKoZIzj0EAwMwZzEbMBkGA1UEAwwSQXBwbGUgUm9vdCBDQSAtIEczMSYwJAYDVQQLDB1BcHBsZSBDZXJ0aWZpY2F0aW9uIEF1dGhvcml0eTETMBEGA1UECgwKQXBwbGUgSW5jLjELMAkGA1UEBhMCVVMwHhcNMTQwNDMwMTgxOTA2WhcNMzkwNDMwMTgxOTA2WjBnMRswGQYDVQQDDBJBcHBsZSBSb290IENBIC0gRzMxJjAkBgNVBAsMHUFwcGxlIENlcnRpZmljYXRpb24gQXV0aG9yaXR5MRMwEQYDVQQKDApBcHBsZSBJbmMuMQswCQYDVQQGEwJVUzB2MBAGByqGSM49AgEGBSuBBAAiA2IABJjpLz1AcqTtkyJygRMc3RCV8cWjTnHcFBbZDuWmBSp3ZHtfTjjTuxxEtX/1H7YyYl3J6YRbTzBPEVoA/VhYDKX1DyxNB0cTddqXl5dvMVztK517IDvYuVTZXpmkOlEKMaNCMEAwHQYDVR0OBBYEFLuw3qFYM4iapIqZ3r6966/ayySrMA8GA1UdEwEB/wQFMAMBAf8wDgYDVR0PAQH/BAQDAgEGMAoGCCqGSM49BAMDA2gAMGUCMQCD6cHEFl4aXTQY2e3v9GwOAEZLuN+yRhHFD/3meoyhpmvOwgPUnPWTxnS4at+qIxUCMG1mihDK1A3UT82NQz60imOlM27jbdoXt2QfyFMm+YhidDkLF1vLUagM6BgD56KyKA==", "base64");

export async function productionVerifier(signedAppTransaction: unknown, purchaseHint?: unknown) {
  const appJWS = signedAppTransaction === undefined ? undefined : jws(signedAppTransaction);
  const hint = appJWS ?? (purchaseHint === undefined ? undefined : jws(purchaseHint));
  let bundleID = previousBundle;
  let payloadAppleID: unknown;
  if (hint) {
    // Unverified fields select a fixed Apple verifier. Neither field authorizes delivery.
    try {
      const payload = obj(JSON.parse(Buffer.from(hint.split(".")[1], "base64url").toString("utf8")));
      if (payload.bundleId !== currentBundle && payload.bundleId !== previousBundle) fail();
      bundleID = payload.bundleId;
      if (appJWS) payloadAppleID = payload.appAppleId;
    } catch { fail("transaction_review"); }
  }
  const pin = Deno.env.get(bundleID === currentBundle ? "SESE_SAO2_APP_APPLE_ID" : "SESE_APP_APPLE_ID");
  let appleID: number;
  if (pin !== undefined) {
    if (!/^[1-9]\d{0,15}$/.test(pin)) fail("service_unavailable");
    appleID = Number(pin);
  } else if (typeof payloadAppleID === "number") {
    appleID = payloadAppleID;
  } else fail("transaction_review");
  if (!Number.isSafeInteger(appleID) || appleID <= 0) fail("transaction_review");
  const verifier = new SignedDataVerifier([appleRoot], true, Environment.PRODUCTION, bundleID, appleID);
  if (appJWS) {
    try {
      const app = await verifier.verifyAndDecodeAppTransaction(appJWS);
      if (app.appAppleId !== appleID || app.bundleId !== bundleID || app.receiptType !== Environment.PRODUCTION) fail();
    } catch { fail("transaction_review"); }
  }
  return { verifier, bundleID };
}

export async function verifyPurchase(
  identity: Awaited<ReturnType<typeof productionVerifier>>, signedTransaction: string, transaction: string, product: string, accountToken: string,
) {
  try {
    const { verifier, bundleID } = identity;
    const evidence = await verifier.verifyAndDecodeTransaction(signedTransaction);
    if (evidence.bundleId !== bundleID || evidence.environment !== Environment.PRODUCTION ||
        evidence.transactionId !== transaction || evidence.productId !== product || evidence.type !== "Consumable" ||
        evidence.inAppOwnershipType !== "PURCHASED" || evidence.appAccountToken?.toLowerCase() !== accountToken ||
        evidence.revocationDate != null || evidence.revocationReason != null ||
        !Number.isSafeInteger(evidence.quantity) || evidence.quantity! < 1 || evidence.quantity! > 10 ||
        typeof evidence.purchaseDate !== "number" || evidence.purchaseDate <= 0 ||
        evidence.purchaseDate > Date.now() + 60000) fail();
    return { quantity: evidence.quantity!, purchaseDate: evidence.purchaseDate };
  } catch { fail("transaction_review"); }
}

// This path supplies Apple-confirmed ownership and product type if the receipt response omits them.
export async function lookupReceiptPurchase(app: AppReceipt, transaction: string, allowMissingToken: boolean): Promise<ReceiptPurchase | undefined> {
  const issuer = Deno.env.get("SESE_STORE_ISSUER_ID");
  const keyID = Deno.env.get("SESE_STORE_KEY_ID");
  const key = Deno.env.get("SESE_STORE_SIGNING_KEY");
  if (!issuer && !keyID && !key) return undefined;
  if (!issuer || !keyID || !key) rejectReceipt("transaction_review", "server_api_credentials");
  const environment = app.environment === "Production" ? Environment.PRODUCTION : Environment.SANDBOX;
  if (environment === Environment.PRODUCTION && !app.appleID) rejectReceipt("transaction_review", "app_identity");
  let signed;
  try {
    const client = new AppStoreServerAPIClient(key.replace(/\\n/g, "\n"), keyID, issuer, app.bundleID, environment);
    signed = (await client.getTransactionInfo(transaction)).signedTransactionInfo;
  } catch { rejectReceipt("service_unavailable", "server_api_request"); }
  if (typeof signed !== "string") rejectReceipt("transaction_review", "server_api_transaction");
  const verifier = new SignedDataVerifier([appleRoot], true, environment, app.bundleID, app.appleID);
  let evidence;
  try {
    evidence = await verifier.verifyAndDecodeTransaction(signed);
  } catch { rejectReceipt("transaction_review", "server_api_signature"); }
  if (evidence.bundleId !== app.bundleID || evidence.environment !== environment || evidence.transactionId !== transaction ||
      evidence.type !== "Consumable" || evidence.inAppOwnershipType !== "PURCHASED" || evidence.revocationDate != null ||
      evidence.revocationReason != null || typeof evidence.productId !== "string" || !Number.isSafeInteger(evidence.quantity) ||
      typeof evidence.purchaseDate !== "number" || !Number.isSafeInteger(evidence.purchaseDate)) {
    rejectReceipt("transaction_review", "server_api_transaction");
  }
  const accountToken = allowMissingToken && evidence.appAccountToken == null ? undefined : receiptAccountToken(evidence.appAccountToken);
  return { accountToken, transaction, product: evidence.productId, quantity: evidence.quantity!, purchaseDate: evidence.purchaseDate };
}
