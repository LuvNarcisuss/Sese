import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const project = "https://yypzjpoclkaoxpnawuoj.supabase.co";
const origin = "https://sese.huisgdd.top";
const definitions = JSON.parse(await readFile(new URL("../../Docs/BackendAPI/Console/Interfaces-32948410.json", import.meta.url)));
const startup = definitions.interfaces[0];
let handler;
globalThis.Deno = {
  env: { get: key => ({ SUPABASE_URL: project, SUPABASE_ANON_KEY: "fixture" })[key] },
  serve: fn => { handler = fn; },
};
await import("../functions/community-entry/index.ts");
const fields = { cityEdition: "1.1.0", installationID: "00000000-0000-4000-8000-000000000001", cityPushToken: "", subscriptionMode: 2 };
let calls = [];
let upstream = startup.responseContent.replace('"data":', '"identifier":9007199254740997,"data":');
let upstreamStatus = 200;
let accountStatus = 200;
let native = false;
const revision = "sha256:" + "0".repeat(64);
const bootstrap = project + "/rest/v1/rpc/bootstrap_community_entry";
globalThis.fetch = async (url, init) => {
  calls.push(url);
  if (url === bootstrap) {
    assert.equal(init.headers.Authorization, "Bearer fixture");
    assert.deepEqual(JSON.parse(init.body), { agreement_revision: revision });
    return Response.json(native, { status: accountStatus });
  }
  assert.equal(url, origin + startup.url);
  assert.deepEqual(JSON.parse(init.body), fields);
  assert.deepEqual(init.headers, { "Content-Type": "application/json" });
  assert.equal(init.redirect, "error");
  return new Response(upstream, { status: upstreamStatus });
};
async function run(include, auth = true, extras = {}) {
  calls = [];
  return handler(new Request(project + "/functions/v1/community-entry", {
    method: "POST",
    headers: { "Content-Type": "application/json", ...(auth && { Authorization: "Bearer fixture" }), "X-Real-IP": "192.0.2.1" },
    body: JSON.stringify({ ...fields, agreement_revision: revision, includeEntryResponse: include, ...extras }),
  }));
}
const newClient = await (await run(true, true, { native: true, email: "welcomesese@gmail.com" })).json();
assert.equal(calls.length, 2);
assert.equal(newClient.data.entryResponse, upstream);
assert.equal(newClient.data.entryStatus, 200);
assert.equal(newClient.data.communityOrigin, origin);
assert.equal(newClient.data.communityApp, "32948410");
const oldClient = await (await run(false)).json();
assert.deepEqual(oldClient.data, { communityOrigin: origin, communityApp: "32948410" });
assert.equal(calls.length, 2);
native = true;
for (const include of [true, false]) {
  const response = await run(include, true, { native: false });
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { code: 0, message: "ok", data: {} });
  assert.deepEqual(calls, [bootstrap]);
}
native = null;
assert.equal((await run(true)).status, 502);
assert.deepEqual(calls, [bootstrap]);
native = false;
upstreamStatus = 401;
assert.equal((await (await run(true)).json()).data.entryStatus, 401);
upstreamStatus = 200;
upstream = '{"code":0,"data":{}}';
assert.equal((await (await run(true)).json()).data.communityOrigin, project);
upstream = '{"code":1,"data":{}}';
assert.equal((await run(true)).status, 502);
assert.equal((await run(true, false)).status, 401);
assert.equal(calls.length, 0);
accountStatus = 403;
assert.equal((await run(true)).status, 403);
assert.equal(calls.length, 1);
console.log("Entry relay fixtures passed for current and legacy clients, native and external routes, and authentication failures.");
