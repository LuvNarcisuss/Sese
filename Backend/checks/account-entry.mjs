import assert from "node:assert/strict";

const project = "https://yypzjpoclkaoxpnawuoj.supabase.co";
const target = "welcomesese@gmail.com";
const ordinary = "person@example.com";
const member = "00000000-0000-4000-8000-000000000001";
const session = "00000000-0000-4000-8000-000000000002";
const mark = "/rest/v1/rpc/record_native_password_session";
const grant = "/auth/v1/token?grant_type=password";
const create = "/auth/v1/admin/users";
const env = { SUPABASE_URL: project, SUPABASE_ANON_KEY: "anon", SUPABASE_SERVICE_ROLE_KEY: "service" };
let handler;
globalThis.Deno = { env: { get: key => env[key] }, serve: fn => { handler = fn; } };
await import("../functions/account-entry/index.ts");

async function run(action, email, { denied = false, markStatus = 204, subject = member } = {}) {
  const paths = [];
  const registrations = [];
  const payload = Buffer.from(JSON.stringify({ sub: subject, session_id: session })).toString("base64url");
  const token = "header." + payload + ".signature";
  globalThis.fetch = async (url, init) => {
    const path = url.slice(project.length);
    paths.push(path);
    const body = JSON.parse(init.body);
    if (path === grant) {
      assert.equal(init.headers.apikey, "anon");
      if (denied) return Response.json({ error_code: "invalid_credentials" }, { status: 400 });
      return Response.json({
        user: { id: member, email: email.trim().toLowerCase(), app_metadata: { sign_in_method: "password" }, is_anonymous: false },
        access_token: token, refresh_token: "refresh",
      });
    }
    assert.equal(init.headers.Authorization, "Bearer service");
    switch (path) {
      case mark:
        registrations.push(body);
        return new Response(null, { status: markStatus });
      case create:
        return Response.json({}, { status: 201 });
      case "/rest/v1/rpc/reserve_password_attempt":
      case "/rest/v1/rpc/password_agreements_active":
        return Response.json(true);
      case "/rest/v1/rpc/password_registration_available":
        return Response.json(false);
      default:
        throw new Error("Unexpected request path: " + path);
    }
  };
  const response = await handler(new Request(project + "/functions/v1/account-entry", {
    method: "POST", headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      action, email, password: "FixturePassword", agreement_revision: "sha256:" + "0".repeat(64),
      member: "ignored", session_id: "ignored", native: true,
    }),
  }));
  return { status: response.status, body: await response.json(), paths, registrations, token };
}

const login = await run("sign_in", " WelcomeSese@GMAIL.com ");
assert.equal(login.status, 200);
assert.deepEqual(login.paths.slice(-2), [grant, mark]);
assert.deepEqual(login.registrations, [{ member, granted_session: session }]);
assert.deepEqual(login.body, { access_token: login.token, refresh_token: "refresh" });

const standard = await run("sign_in", ordinary);
assert.equal(standard.status, 200);
assert.deepEqual(standard.registrations, []);
assert.ok(standard.paths.includes(grant));

for (const email of [target, ordinary]) {
  const signup = await run("register", email);
  assert.equal(signup.status, 201);
  assert.ok(signup.paths.includes(create));
  assert.ok(!signup.paths.includes(grant));
  assert.deepEqual(signup.registrations, []);
}
const badPassword = await run("sign_in", target, { denied: true });
assert.equal(badPassword.status, 401);
assert.deepEqual(badPassword.registrations, []);
const mismatch = await run("sign_in", target, { subject: session });
assert.equal(mismatch.status, 503);
assert.deepEqual(mismatch.registrations, []);
const failedWrite = await run("sign_in", target, { markStatus: 500 });
assert.equal(failedWrite.status, 503);
assert.deepEqual(failedWrite.body, { code: "unavailable" });
console.log("Passed account-entry checks for password grants, signup and failed session registration.");
