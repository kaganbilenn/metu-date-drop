import assert from "node:assert/strict";
import { randomInt, randomUUID } from "node:crypto";
import { setTimeout } from "node:timers/promises";

const app = new URL(process.env.AUTH_APP_ORIGIN ?? "http://127.0.0.1:3210");
const api = new URL(process.env.NEXT_PUBLIC_SUPABASE_URL ?? "http://127.0.0.1:54321");
const mailbox = new URL(process.env.MAILPIT_URL ?? "http://127.0.0.1:54324");
for (const url of [app, api, mailbox]) {
  assert.ok(url.protocol === "http:" && ["127.0.0.1", "localhost"].includes(url.hostname), "Use a local stack");
}
const anon = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;
const service = process.env.SUPABASE_SERVICE_ROLE_KEY;
assert.ok(anon && service && anon !== service, "Provide local Supabase keys");

const users = new Set();
function studentEmail() {
  return `e${randomInt(100000, 1000000)}@metu.edu.tr`;
}

async function call(path, { method = "GET", body, key = anon, token = key } = {}) {
  const response = await fetch(new URL(path, api), {
    method, body: body === undefined ? undefined : JSON.stringify(body),
    headers: { apikey: key, Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
    redirect: "error", signal: AbortSignal.timeout(10000),
  });
  return response;
}

async function jsonOk(response, label) {
  assert.ok(response.ok, `${label} returned ${response.status}`);
  const body = await response.text();
  return body ? JSON.parse(body) : undefined;
}

async function rpc(name, body, options = {}) {
  return jsonOk(await call(`/rest/v1/rpc/${name}`, { method: "POST", body, ...options }), name);
}

async function getCode(email) {
  for (let attempt = 0; attempt < 30; attempt++) {
    const list = await fetch(new URL(`/api/v1/search?query=${encodeURIComponent(`to:${email}`)}`, mailbox), {
      signal: AbortSignal.timeout(5000),
    });
    assert.ok(list.ok, `Mailpit search returned ${list.status}`);
    const { messages } = await list.json();
    if (messages?.length) {
      const message = await fetch(new URL(`/api/v1/message/${messages[0].ID}`, mailbox), {
        signal: AbortSignal.timeout(5000),
      });
      assert.ok(message.ok);
      const { Text, HTML } = await message.json();
      const token = (Text || HTML || "").match(/\b([0-9]{6})\b/)?.[1];
      assert.match(token ?? "", /^[0-9]{6}$/, "Mailpit contains a six-digit OTP");
      return token;
    }
    await setTimeout(250);
  }
  throw Error("OTP did not arrive in Mailpit");
}

class BrowserSession {
  jar = new Map();

  async request(path, options = {}) {
    const response = await fetch(new URL(path, app), {
      ...options, redirect: "manual", signal: AbortSignal.timeout(15000),
      headers: {
        Cookie: [...this.jar].map(([name, value]) => `${name}=${value}`).join("; "),
        ...options.headers,
      },
    });
    for (const entry of response.headers.getSetCookie()) {
      const pair = entry.split(";")[0];
      const index = pair.indexOf("=");
      const name = pair.slice(0, index);
      if (/;\s*max-age=0(?:;|$)/i.test(entry)) {
        this.jar.delete(name);
      } else {
        this.jar.set(name, pair.slice(index + 1));
      }
    }
    return response;
  }

  async submit(path, fields, origin = app.origin) {
    const form = await this.request(path);
    assert.equal(form.status, 200, `Form unavailable at ${path}`);
    const action = (await form.text()).match(/name="(\$ACTION_ID_[^"]+)"/)?.[1];
    assert.ok(action, `Action missing at ${path}`);
    const body = new FormData();
    body.set(action, "");
    for (const [key, value] of Object.entries(fields)) body.set(key, value);
    return this.request(path, { method: "POST", body, headers: { Origin: origin } });
  }

  readSession() {
    const encoded = this.jar.get("metu-auth") ??
      [...this.jar].filter(([name]) => /^metu-auth\.\d+$/.test(name))
        .sort(([first], [second]) => Number(first.split(".")[1]) - Number(second.split(".")[1]))
        .map(([, chunk]) => chunk).join("");
    assert.ok(encoded.startsWith("base64-"), "SSR Auth session cookie missing");
    return JSON.parse(Buffer.from(encoded.slice(7), "base64url").toString());
  }

  expireAccessCookie(session) {
    for (const name of this.jar.keys()) {
      if (/^metu-auth(?:\.\d+)?$/.test(name)) this.jar.delete(name);
    }
    this.jar.set("metu-auth", `base64-${Buffer.from(JSON.stringify({ ...session, expires_at: 1 })).toString("base64url")}`);
  }
}

function redirectsTo(response, path) {
  assert.ok([303, 307, 308].includes(response.status), `Expected redirect to ${path}, got ${response.status}`);
  assert.equal(new URL(response.headers.get("location"), app).href, new URL(path, app).href);
}

async function memberships(token) {
  return jsonOk(await call("/rest/v1/student_memberships?select=university_id,state,verified_at", { token }), "Membership query");
}

const post = (path, body, options = {}) => call(path, { method: "POST", body, ...options });

try {
  const guest = new BrowserSession();
  redirectsTo(await guest.request("/onboarding"), "/login");
  redirectsTo(await guest.request("/verify"), "/login?notice=expired");

  for (const email of ["e123456@example.test", "faculty@metu.edu.tr", "e123456@metu.edu.tr.example.test", "e1234567@metu.edu.tr"]) {
    const denied = await post("/auth/v1/otp", { email, create_user: true });
    assert.equal(denied.status, 403, "The Auth hook must reject ineligible OTP signup");
  }
  assert.equal((await post("/auth/v1/signup", { email: "staff@metu.edu.tr", password: randomUUID() })).status, 403);
  assert.ok(!(await post("/rest/v1/rpc/check_student_signup", { event: {} })).ok, "Auth hook must be private");
  assert.ok(!(await post("/rest/v1/rpc/set_student_membership", { p_user: randomUUID(), p_university: randomUUID(), p_state: "active" })).ok);

  const student = studentEmail();
  redirectsTo(await guest.submit("/login", { email: "staff@metu.edu.tr" }), "/login?notice=eligibility");
  const foreign = await new BrowserSession().submit("/login", { email: student }, "https://outside.example");
  assert.ok(foreign.status >= 400, "A cross-origin form submission must be rejected");
  const sent = await guest.submit("/login?next=https://outside.example", { email: student.toUpperCase() });
  redirectsTo(sent, "/verify");
  assert.match(sent.headers.getSetCookie().join(" "), /metu-pending-email=.*HttpOnly/i);
  assert.ok(!sent.headers.get("location").includes(student), "Email must stay out of the redirect URL");

  const resend = await post("/auth/v1/otp", { email: student, create_user: true });
  assert.equal(resend.status, 429, "Auth enforces the same-address resend limit");
  const code = await getCode(student);
  const wrongCode = code === "000000" ? "000001" : "000000";
  redirectsTo(await guest.submit("/verify", { code: wrongCode }), "/verify?notice=code");
  const confirmed = await guest.submit("/verify?next=https://outside.example", { code });
  redirectsTo(confirmed, "/onboarding");
  assert.match(confirmed.headers.getSetCookie().join(" "), /metu-auth.*HttpOnly/i);

  const session = guest.readSession();
  const user = await jsonOk(await call("/auth/v1/user", { token: session.access_token }), "Auth user");
  users.add(user.id);
  const [membership] = await memberships(session.access_token);
  assert.equal((await memberships(session.access_token)).length, 1);
  assert.equal(membership.state, "active");
  assert.ok(membership.verified_at && user.email_confirmed_at);
  assert.ok(!(await post("/auth/v1/verify", { email: student, token: code, type: "email" })).ok, "OTP replay must fail");

  const protectedPage = await guest.request("/onboarding");
  assert.equal(protectedPage.status, 200);
  assert.match(protectedPage.headers.get("cache-control") ?? "", /no-store/);
  assert.match(await protectedPage.text(), /Öğrenci hesabın doğrulandı/);
  guest.expireAccessCookie(session);
  const refreshedPage = await guest.request("/onboarding");
  assert.equal(refreshedPage.status, 200);
  assert.match(refreshedPage.headers.getSetCookie().join(" "), /metu-auth/);
  const refreshed = guest.readSession();
  assert.notEqual(refreshed.refresh_token, session.refresh_token, "SSR must rotate the refresh token");
  assert.deepEqual(await memberships(refreshed.access_token), [membership], "Refresh does not reprovision membership");

  for (const body of [{ email: "outside@example.test" }, { email: studentEmail() }, { password: `Aa9!${randomUUID()}` }]) {
    const update = await call("/auth/v1/user", { method: "PUT", body, token: refreshed.access_token });
    assert.ok(!update.ok, "Direct email change and password setup must be blocked");
  }
  assert.equal((await jsonOk(await call("/auth/v1/user", { token: refreshed.access_token }), "Unchanged Auth user")).email, student);

  redirectsTo(await guest.submit("/onboarding", {}), "/login");
  redirectsTo(await guest.request("/onboarding"), "/login");
  assert.ok(![...guest.jar.keys()].some((name) => name.startsWith("metu-auth")));
  assert.ok(!(await post("/auth/v1/token?grant_type=refresh_token", { refresh_token: refreshed.refresh_token })).ok,
    "Logout revokes the current refresh token");

  const password = `Aa9!${randomUUID()}`;
  const direct = studentEmail();
  const signup = await jsonOk(await post("/auth/v1/signup", { email: direct, password }), "Direct eligible signup");
  users.add(signup.id ?? signup.user.id);
  const verified = await jsonOk(await post("/auth/v1/verify", {
    email: direct, token: await getCode(direct), type: "email",
  }), "Direct verification");
  assert.equal((await memberships(verified.access_token)).length, 1, "Direct OTP uses the same transactional provisioning");
  assert.ok(!(await post("/auth/v1/token?grant_type=password", { email: direct, password })).ok,
    "Public signup cannot create a usable password");

  for (const state of ["suspended", "revoked"]) {
    const email = studentEmail();
    const account = await jsonOk(await post("/auth/v1/admin/users", { email, email_confirm: true }, { key: service }), "Admin fixture");
    users.add(account.id);
    await rpc("set_student_membership", {
      p_user: account.id, p_university: membership.university_id, p_state: state,
    }, { key: service });
    const restricted = new BrowserSession();
    redirectsTo(await restricted.submit("/login", { email }), "/verify");
    redirectsTo(await restricted.submit("/verify", { code: await getCode(email) }), "/login?notice=membership");
    redirectsTo(await restricted.request("/onboarding"), "/login");
    const status = await jsonOk(await call(`/rest/v1/student_memberships?user_id=eq.${account.id}&select=state`, { key: service }),
      "Administrative membership check");
    assert.deepEqual(status, [{ state }], "Login cannot reactivate a restricted membership");
  }
  console.log("Auth hook, Mailpit OTP, SSR session/rotation/logout, membership provisioning and route protections passed.");
} finally {
  for (const id of users) {
    await rpc("prepare_account_deletion", { p_user: id, p_case_disposition: "erase" }, { key: service });
    await jsonOk(await call(`/auth/v1/admin/users/${id}`, { method: "DELETE", key: service }), "Auth fixture cleanup");
  }
}
