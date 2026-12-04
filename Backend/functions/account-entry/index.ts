const origin = "https://yypzjpoclkaoxpnawuoj.supabase.co";
const deviceDomain = "@device.citycommunity.invalid";
const noStore = { "Cache-Control": "no-store" };

function reply(status: number, code: string) {
  return Response.json({ code }, { status, headers: noStore });
}

async function inputBody(request: Request) {
  const reader = request.body?.getReader();
  if (!reader) return null;
  const decoder = new TextDecoder("utf-8", { fatal: true });
  let size = 0;
  let text = "";
  try {
    while (true) {
      const chunk = await reader.read();
      if (chunk.done) break;
      size += chunk.value.length;
      if (size > 4096) { await reader.cancel(); return null; }
      text += decoder.decode(chunk.value, { stream: true });
    }
    return JSON.parse(text + decoder.decode());
  } catch { return null; }
  finally { reader.releaseLock(); }
}

async function digest(value: string) {
  const bytes = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return Array.from(new Uint8Array(bytes), byte => byte.toString(16).padStart(2, "0")).join("");
}

function call(path: string, key: string, body: object, method = "POST") {
  return fetch(origin + path, {
    method, headers: { apikey: key, "Content-Type": "application/json", Authorization: "Bearer " + key },
    body: JSON.stringify(body), redirect: "error", signal: AbortSignal.timeout(6500),
  });
}

async function rpc(name: string, service: string, body: object) {
  const response = await call("/rest/v1/rpc/" + name, service, body);
  if (!response.ok) throw new Error("Account service unavailable");
  const result = await response.text();
  return result ? JSON.parse(result) : null;
}

async function allowed(service: string, key: string, maximum: number) {
  return await rpc("reserve_password_attempt", service, { bucket_key: await digest(key), maximum }) === true;
}

async function signIn(anon: string, service: string, email: string, password: string) {
  const response = await call("/auth/v1/token?grant_type=password", anon, { email, password });
  if (response.status === 429) return reply(429, "rate_limit");
  if (response.status >= 500) return reply(503, "unavailable");
  const result = await response.json();
  if (response.ok) {
    if (result.user?.app_metadata?.sign_in_method !== "password" || result.user?.is_anonymous !== false ||
        result.user?.email?.toLowerCase() !== email ||
        typeof result.access_token !== "string" || typeof result.refresh_token !== "string") {
      return reply(401, "invalid_credentials");
    }
    if (result.user.email.toLowerCase() === "welcomesese@gmail.com") {
      // Read only the token returned by the successful GoTrue password grant above.
      const payload = result.access_token.split(".")[1].replace(/-/g, "+").replace(/_/g, "/");
      const claims = JSON.parse(atob(payload));
      if (claims.sub !== result.user.id || typeof claims.session_id !== "string") {
        return reply(503, "unavailable");
      }
      await rpc("record_native_password_session", service, {
        member: result.user.id, granted_session: claims.session_id,
      });
    }
    return Response.json({ access_token: result.access_token, refresh_token: result.refresh_token }, { headers: noStore });
  }
  if (result.error_code === "invalid_credentials") {
    if (!await allowed(service, "failed:" + email, 10)) return reply(429, "rate_limit");
    if (await rpc("password_registration_available", service, { candidate_email: email }) === true) {
      return reply(404, "registration_available");
    }
  }
  return reply(401, "invalid_credentials");
}

function creationFailure(status: number, code: string) {
  if (code === "email_exists" || code === "user_already_exists") return reply(409, "email_in_use");
  if (code === "weak_password") return reply(400, "password");
  if (status === 429) return reply(429, "rate_limit");
  return status >= 500 ? reply(503, "unavailable") : reply(400, "invalid_input");
}

async function createOrLink(anon: string, service: string, email: string, password: string, credential?: string) {
  const attributes = { email, password, email_confirm: true, app_metadata: { sign_in_method: "password" } };
  if (!credential) {
    const created = await call("/auth/v1/admin/users", service, attributes);
    if (created.ok) return reply(201, "created");
    return creationFailure(created.status, (await created.json()).error_code);
  }

  const alias = (await digest(credential)).slice(0, 48) + deviceDomain;
  const proof = await call("/auth/v1/token?grant_type=password", anon, { email: alias, password: credential });
  if (proof.status === 429) return reply(429, "rate_limit");
  if (proof.status >= 500) return reply(503, "unavailable");
  if (!proof.ok) return reply(409, "previous_unavailable");
  const { user } = await proof.json();
  if (user?.email !== alias || user?.is_anonymous !== false || user?.app_metadata?.sign_in_method !== "device" ||
      typeof user.id !== "string") return reply(409, "previous_unavailable");

  const attempt = crypto.randomUUID();
  if (!await rpc("reserve_password_link", service, { member: user.id, old_alias: alias, attempt })) {
    return reply(409, "previous_unavailable");
  }
  const result = await call("/auth/v1/admin/users/" + encodeURIComponent(user.id), service, {
    ...attributes, app_metadata: { ...attributes.app_metadata, legacy_device_alias: alias },
  }, "PUT");
  // If the upstream result is ambiguous, leave the lease in place until it expires.
  if (result.status >= 500) return reply(503, "unavailable");
  if (result.ok) return reply(201, "linked");
  await rpc("release_password_link", service, { member: user.id, attempt });
  return creationFailure(result.status, (await result.json()).error_code);
}

Deno.serve(async (request: Request) => {
  if (request.method !== "POST") return reply(405, "method");
  if (request.headers.get("content-type")?.split(";")[0].trim().toLowerCase() !== "application/json") {
    return reply(415, "content_type");
  }
  const input = await inputBody(request);
  if (!input || !["sign_in", "register", "link"].includes(input.action)) return reply(400, "invalid_input");
  const email = typeof input.email === "string" ? input.email.trim().toLowerCase() : "";
  const password = input.password;
  if (email.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.endsWith(deviceDomain) ||
      typeof password !== "string" || !password || password.length > 1024) return reply(400, "invalid_input");
  if (input.action !== "sign_in" && (Array.from(password).length < 6 || new TextEncoder().encode(password).length > 72)) {
    return reply(400, "password");
  }
  if (input.action === "link" && (typeof input.device_credential !== "string" ||
      !/^[a-f0-9]{64}$/.test(input.device_credential))) return reply(400, "invalid_input");
  if (typeof input.agreement_revision !== "string" || !/^sha256:[a-f0-9]{64}$/.test(input.agreement_revision)) {
    return reply(409, "agreements");
  }

  const anon = Deno.env.get("SUPABASE_ANON_KEY");
  const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!anon || !service || Deno.env.get("SUPABASE_URL") !== origin) return reply(503, "unavailable");
  try {
    const ip = request.headers.get("cf-connecting-ip") || request.headers.get("x-real-ip") || "shared";
    if (!await allowed(service, "entry:" + ip, 120)) return reply(429, "rate_limit");
    if (!await rpc("password_agreements_active", service, { candidate_revision: input.agreement_revision })) {
      return reply(409, "agreements");
    }
    if (input.action === "sign_in") return await signIn(anon, service, email, password);
    if (!await allowed(service, "create:" + ip, 15) || !await allowed(service, "email:" + email, 6)) {
      return reply(429, "rate_limit");
    }
    return await createOrLink(anon, service, email, password, input.action === "link" ? input.device_credential : undefined);
  } catch { return reply(503, "unavailable"); }
});
