import { fail, obj, rejectReceipt, remoteJSON, uuid } from "./district-api.ts";
import type { Fields } from "./district-api.ts";

export type StoreEnvironment = "Production" | "Sandbox";
export type AppReceipt = {
  bundleID: string; environment: StoreEnvironment; appleID?: number;
  purchases: Map<string, Fields | null>; latest: Map<string, Fields | null>;
};
export type ReceiptPurchase = {
  transaction: string; product: string; quantity: number; purchaseDate: number; accountToken?: string;
};

const receiptURLs = {
  Production: "https://buy.itunes.apple.com/verifyReceipt",
  Sandbox: "https://sandbox.itunes.apple.com/verifyReceipt",
};

// verifyReceipt does not identify the product type for every transaction. These identifiers
// are the app's known consumables, including the 5,150 pack from earlier versions.
const consumables = new Set([
  "uohawcxkafqpasyj", "mzrzpodxjhimaake", "mdlygzxdpozvvlbw", "dcfaerebmpzalupy", "neiku_98",
  "xxxtadehqhqxgkwn", "vfjqemzkpltxrhdc", "qotneepcamgqzzcw", "gwnrbskxvtdqhyfm", "cwunwzuwnpqpyrgu",
]);

export function bundle(value: unknown): string {
  if (value !== "im.seex.sao2" && value !== "com.sese.citycommunit") fail();
  return value;
}

export function receiptData(value: unknown): string {
  if (typeof value !== "string" || value.length < 4 || value.length > 3 * 1024 * 1024 ||
      value.length % 4 !== 0 || !/^[A-Za-z\d+/]+={0,2}$/.test(value)) fail();
  return value;
}

async function appleReply(receipt: string, environment: StoreEnvironment) {
  try {
    const response = await fetch(receiptURLs[environment], {
      method: "POST", redirect: "error", signal: AbortSignal.timeout(8000),
      headers: { "Content-Type": "application/json" }, body: JSON.stringify({ "receipt-data": receipt }),
    });
    if (!response.ok) throw new Error();
    return await remoteJSON(response, 12 * 1024 * 1024);
  } catch { rejectReceipt("service_unavailable", "apple_transport"); }
}

export async function verifyAppReceipt(receipt: string, bundleID: string): Promise<AppReceipt> {
  let environment: StoreEnvironment = "Production";
  let reply = await appleReply(receipt, environment);
  if (reply.status === 21007) {
    environment = "Sandbox";
    reply = await appleReply(receipt, environment);
  }
  const status = typeof reply.status === "number" && Number.isSafeInteger(reply.status) ? reply.status : undefined;
  if (status === 21005 || status === 21009 || reply.is_retryable === true ||
      (status !== undefined && status >= 21100 && status <= 21199)) rejectReceipt("service_unavailable", "apple_status", status);
  if (status !== 0) rejectReceipt("transaction_review", "apple_status", status);
  if (reply.environment !== environment) rejectReceipt("transaction_review", "apple_environment");
  const app = obj(reply.receipt);
  if (app.bundle_id !== bundleID) rejectReceipt("ownership_conflict", "app_identity");
  const appleID = app.app_item_id ?? app.adam_id;
  if (environment === "Production") {
    const pin = Deno.env.get(bundleID === "im.seex.sao2" ? "SESE_SAO2_APP_APPLE_ID" : "SESE_APP_APPLE_ID");
    if (pin !== undefined && String(appleID) !== pin) rejectReceipt("ownership_conflict", "app_identity");
  }
  return {
    bundleID, environment, appleID: typeof appleID === "number" && Number.isSafeInteger(appleID) && appleID > 0 ? appleID : undefined,
    purchases: transactionRows(app.in_app), latest: transactionRows(reply.latest_receipt_info),
  };
}

function value(value: unknown): number {
  if (typeof value !== "string" || !/^[1-9]\d{0,15}$/.test(value)) rejectReceipt("transaction_review", "transaction_fields");
  const number = Number(value);
  if (!Number.isSafeInteger(number)) rejectReceipt("transaction_review", "transaction_fields");
  return number;
}

function transactionRows(rows: unknown): Map<string, Fields | null> {
  const result = new Map<string, Fields | null>();
  if (Array.isArray(rows)) {
    for (const row of rows) {
      if (typeof row?.transaction_id === "string") {
        result.set(row.transaction_id, result.has(row.transaction_id) ? null : row);
      }
    }
  }
  return result;
}

export function receiptAccountToken(raw: unknown): string {
  try { return uuid(raw); } catch { return rejectReceipt("transaction_review", "account_token"); }
}

type Lookup = (app: AppReceipt, transaction: string, allowMissingToken: boolean) => Promise<ReceiptPurchase | undefined>;
export async function receiptPurchase(app: AppReceipt, transaction: string, product: string, lookup: Lookup,
  sandboxQueueRecovery = false): Promise<ReceiptPurchase> {
  const record = app.purchases.get(transaction), latest = app.latest.get(transaction);
  if (record === null || latest === null) rejectReceipt("transaction_review", "transaction_duplicate");
  // A fresh Apple lookup alone is insufficient: this exact receipt is also forwarded for external fulfillment.
  if (!record) rejectReceipt("receipt_missing_transaction", "transaction_missing");
  const quantity = value(record.quantity), purchaseDate = value(record.purchase_date_ms);
  if (quantity > 10 || purchaseDate > Date.now() + 60000) rejectReceipt("transaction_review", "transaction_fields");
  let accountToken: string | undefined;
  for (const row of latest ? [record, latest] : [record]) {
    if (row.product_id !== product) rejectReceipt("transaction_review", "transaction_product");
    if (value(row.quantity) !== quantity || value(row.purchase_date_ms) !== purchaseDate) rejectReceipt("transaction_review", "transaction_fields");
    if (row.original_transaction_id !== transaction) rejectReceipt("transaction_review", "transaction_origin");
    if (row.cancellation_date != null || row.cancellation_date_ms != null || row.cancellation_date_pst != null || row.cancellation_reason != null) {
      rejectReceipt("transaction_review", "transaction_cancelled");
    }
    if (row.expires_date != null || row.expires_date_ms != null || row.expires_date_pst != null ||
        (row.in_app_ownership_type != null && row.in_app_ownership_type !== "PURCHASED")) {
      rejectReceipt("transaction_review", "transaction_type");
    }
    if (row.app_account_token != null) {
      const token = receiptAccountToken(row.app_account_token);
      if (accountToken && token !== accountToken) rejectReceipt("ownership_conflict", "account_token");
      accountToken = token;
    }
  }
  const knownConsumable = consumables.has(product);
  if (accountToken && knownConsumable) return { transaction, product, quantity, purchaseDate, accountToken };
  const allowMissingToken = sandboxQueueRecovery && app.environment === "Sandbox" && knownConsumable && !accountToken;
  const evidence = await lookup(app, transaction, allowMissingToken);
  if (!evidence) {
    if (allowMissingToken) return { transaction, product, quantity, purchaseDate };
    rejectReceipt("transaction_review", "server_api_credentials");
  }
  if (evidence.transaction !== transaction || evidence.product !== product || evidence.quantity !== quantity ||
      evidence.purchaseDate !== purchaseDate || (accountToken && evidence.accountToken !== accountToken)) {
    rejectReceipt("transaction_review", "server_api_transaction");
  }
  if (!evidence.accountToken && !allowMissingToken) rejectReceipt("transaction_review", "account_token");
  return evidence;
}
