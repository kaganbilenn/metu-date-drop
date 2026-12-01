import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { setTimeout } from "node:timers/promises";

const base = new URL(process.env.NEXT_PUBLIC_SUPABASE_URL ?? "http://127.0.0.1:54321");
assert.equal(base.origin, "http://127.0.0.1:54321", "Use the disposable local Supabase stack");
const app = new URL(process.env.PHOTO_TEST_APP_URL ?? "http://127.0.0.1:3210");
assert.ok(app.protocol === "http:" && app.hostname === "127.0.0.1", "Use a loopback Next.js server");
const anon = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;
const service = process.env.SUPABASE_SERVICE_ROLE_KEY;
assert.ok(anon && service && anon !== service, "Provide the local anon and service-role keys");

async function request(path, { method = "GET", key = anon, jwt = key, body, headers = {} } = {}) {
  const url = new URL(path, base);
  assert.equal(url.origin, base.origin, "Refusing to send credentials outside loopback");
  return fetch(url, {
    method,
    headers: { apikey: key, Authorization: `Bearer ${jwt}`, ...headers },
    body: body === undefined ? undefined : Buffer.isBuffer(body) ? body : JSON.stringify(body),
    redirect: "error",
    signal: AbortSignal.timeout(15000),
  });
}

async function ok(path, options) {
  const response = await request(path, options);
  assert.ok(response.ok, `${options?.method ?? "GET"} ${path.split("?")[0]} returned ${response.status}`);
  return response;
}

async function denied(path, options) {
  const response = await request(path, options);
  assert.ok([400, 401, 403, 404].includes(response.status), `Expected denial, received ${response.status}`);
}

const admin = { key: service };
const json = { "Content-Type": "application/json" };
const post = (body, credentials) => ({ method: "POST", headers: json, body, ...credentials });

async function rpc(name, body, credentials) {
  const response = await ok(`/rest/v1/rpc/${name}`, post(body, credentials));
  const value = await response.text();
  return value ? JSON.parse(value) : undefined;
}

const university = randomUUID();
const p_university = university;
const p_object_key = randomUUID();
const p_cycle = randomUUID();
const domain = `${university}.example.test`;
const users = new Set();
const bucket = "/storage/v1/object";
const object = `profile-photos/${p_object_key}`;
const downloadPath = `${bucket}/authenticated/${object}`;
const signPath = `${bucket}/sign/${object}`;
const photoUrl = new URL(`/api/profile-photos/${p_university}/${p_object_key}`, app);
const password = randomUUID();

async function checkPhoto(credentials, status, expectedBody) {
  const headers = credentials ? { Authorization: `Bearer ${credentials.jwt}` } : {};
  const response = await fetch(photoUrl, { headers, redirect: "error", signal: AbortSignal.timeout(15000) });
  assert.equal(response.status, status);
  assert.match(response.headers.get("cache-control") ?? "", /\bno-store\b/);
  assert.match(response.headers.get("vary") ?? "", /\bauthorization\b/i);
  assert.equal(response.headers.get("location"), null);
  if (expectedBody) {
    assert.equal(response.headers.get("content-type"), "image/png");
    assert.deepEqual(Buffer.from(await response.arrayBuffer()), expectedBody);
  }
}

async function createUser(name, confirmed) {
  const email = `${name}@${domain}`;
  const response = await ok("/auth/v1/admin/users", post({ email, password, email_confirm: confirmed }, admin));
  const { id } = await response.json();
  assert.ok(id);
  users.add(id);
  return { email, id };
}

async function signIn(email) {
  const response = await ok("/auth/v1/token?grant_type=password", post({ email, password }));
  const { access_token } = await response.json();
  assert.ok(access_token);
  return { jwt: access_token };
}

async function deleteAccount(id) {
  await rpc("prepare_account_deletion", { p_user: id, p_case_disposition: "erase" }, admin);
  await ok(`/auth/v1/admin/users/${id}`, { method: "DELETE", ...admin });
  users.delete(id);
}

try {
  await ok("/rest/v1/universities", post({
    id: university, slug: university, time_zone: "UTC",
    max_bio_length: 250, max_profile_photos: 2, max_profile_interests: 3,
  }, admin));
  await ok("/rest/v1/university_email_domains", post({ university_id: university, domain }, admin));

  const owner = await createUser("owner", false);
  const viewer = await createUser("viewer", true);
  const declining = await createUser("declining", true);
  const expiring = await createUser("expiring", true);
  const suspended = await createUser("suspended", true);
  const activate = (id) => ({ p_university, p_user: id, p_state: "active" });

  const unconfirmed = await request("/rest/v1/rpc/set_student_membership", post(activate(owner.id), admin));
  assert.equal((await unconfirmed.json()).code, "42501");
  await ok(`/auth/v1/admin/users/${owner.id}`, { ...post({ email_confirm: true }, admin), method: "PUT" });
  await rpc("set_student_membership", activate(owner.id), admin);
  for (const student of [viewer, declining, expiring, suspended]) {
    await rpc("set_student_membership", activate(student.id), admin);
    student.credentials = await signIn(student.email);
  }

  const ownerCredentials = await signIn(owner.email);
  const viewerCredentials = viewer.credentials;
  for (const credentials of [ownerCredentials, viewerCredentials]) {
    const response = await ok("/rest/v1/student_memberships?select=user_id", credentials);
    assert.equal((await response.json()).length, 1);
  }

  await rpc("save_profile", {
    p_university, p_display_name: "Storage test", p_department: null, p_bio: null, p_visible: true, p_interests: [],
  }, ownerCredentials);

  // Valid 1×1 PNG. The upload uses server ownership, matching the intended Storage flow.
  const photo = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jA24AAAAASUVORK5CYII=", "base64");
  await ok(`${bucket}/${object}`, {
    method: "POST", headers: { "Content-Type": "image/png", "Cache-Control": "no-store" }, body: photo, ...admin,
  });
  await rpc("register_profile_photo", { p_university, p_user: owner.id, p_object_key, p_position: 0 }, admin);

  const authorize = (credentials) => rpc("authorize_profile_photo", { p_university, p_object_key }, credentials);
  assert.equal(await authorize(ownerCredentials), true);
  assert.equal(await authorize(viewerCredentials), false);
  await checkPhoto(undefined, 401);
  await checkPhoto({ jwt: "invalid" }, 401);
  await checkPhoto(viewerCredentials, 404);
  await checkPhoto(ownerCredentials, 200, photo);
  await denied(`${bucket}/public/${object}`);
  await denied(downloadPath, ownerCredentials);
  await denied(signPath, post({ expiresIn: 60 }, ownerCredentials));

  const closes = Date.now() + 6000;
  const expiryCycle = randomUUID();
  const expires = closes + 8000;
  const schedule = {
    university_id: university,
    week_of: new Date().toISOString().slice(0, 10),
    opens_at: new Date(closes - 60000).toISOString(), closes_at: new Date(closes).toISOString(),
    reveals_at: new Date(closes).toISOString(), max_matches_per_student: 3,
    is_test: true, participation_requirements: [],
  };
  for (const [id, mode, acceptUntil, students] of [
    [p_cycle, "date", closes + 60000, [viewer, declining, suspended]],
    [expiryCycle, "friend", expires, [expiring]],
  ]) {
    await ok("/rest/v1/matching_cycles", post({
      ...schedule, id, mode, accept_until: new Date(acceptUntil).toISOString(),
      access_until: new Date(acceptUntil + 60000).toISOString(),
    }, admin));
    for (const credentials of [ownerCredentials, ...students.map((student) => student.credentials)]) {
      await rpc("set_cycle_opt_in", { p_university, p_cycle: id, p_enabled: true }, credentials);
    }
  }
  await setTimeout(Math.max(0, closes - Date.now()) + 200);
  await rpc("publish_matches", {
    p_university, p_cycle, p_pairs: [viewer, declining, suspended].map(({ id }) => ({ student_a: owner.id, student_b: id })),
  }, admin);
  await rpc("publish_matches", {
    p_university, p_cycle: expiryCycle, p_pairs: [{ student_a: owner.id, student_b: expiring.id }],
  }, admin);
  for (const student of [viewer, declining, expiring, suspended]) {
    await checkPhoto(student.credentials, 200, photo);
  }

  assert.equal(await authorize(viewerCredentials), true);
  assert.deepEqual(Buffer.from(await (await ok(downloadPath, admin)).arrayBuffer()), photo);
  await denied(downloadPath, viewerCredentials);
  await denied(signPath, post({ expiresIn: 60 }, viewerCredentials));

  // A privileged signer can issue a bearer URL. Exercise the legacy-link case separately.
  const signed = await (await ok(signPath, post({ expiresIn: 120 }, admin))).json();
  const signedPath = signed.signedURL.startsWith("/storage/v1/") ? signed.signedURL : `/storage/v1${signed.signedURL}`;
  await ok(signedPath);

  await rpc("set_student_block", { p_university, p_other: viewer.id, p_blocked: true }, ownerCredentials);
  assert.equal(await authorize(viewerCredentials), false);
  await checkPhoto(viewerCredentials, 404);
  await denied(downloadPath, viewerCredentials);
  await denied(signPath, post({ expiresIn: 60 }, viewerCredentials));
  const stillValid = (await request(signedPath)).ok;
  console.log(stillValid
    ? "Privileged bearer URL remains valid after block while the object exists."
    : "Privileged bearer URL denied after block.");

  const [{ match_id }] = await rpc("get_my_matches", { p_university }, declining.credentials);
  await rpc("respond_to_match", { p_university, p_cycle, p_match: match_id, p_decision: "declined" }, declining.credentials);
  await checkPhoto(declining.credentials, 404);
  await rpc("set_student_membership", { ...activate(suspended.id), p_state: "suspended" }, admin);
  await checkPhoto(suspended.credentials, 404);
  await setTimeout(Math.max(0, expires - Date.now()) + 200);
  await checkPhoto(expiring.credentials, 404);

  const premature = await request(`/auth/v1/admin/users/${owner.id}`, { method: "DELETE", ...admin });
  assert.ok(!premature.ok, "Auth Admin deletion must wait for application cleanup");
  await deleteAccount(owner.id);
  await denied(`/auth/v1/admin/users/${owner.id}`, admin);
  assert.equal(await authorize(ownerCredentials), false);
  assert.equal(await authorize(viewerCredentials), false);

  const queue = await rpc("get_photo_deletions", { p_limit: 500 }, admin);
  assert.ok(queue.some(({ object_key }) => object_key === p_object_key));
  await ok(`${bucket}/profile-photos`, { ...post({ prefixes: [p_object_key] }, admin), method: "DELETE" });
  await rpc("complete_photo_deletion", { p_object_key }, admin);
  await rpc("complete_photo_deletion", { p_object_key }, admin);
  await denied(signedPath);
  await checkPhoto(ownerCredentials, 404);
  console.log("Auth Admin, Storage policies, photo authorization revocation and object deletion passed.");
} finally {
  for (const id of users) {
    await deleteAccount(id);
  }
  // Idempotent cleanup. The isolated university/cycle fixtures remain in the disposable stack.
  await ok(`${bucket}/profile-photos`, { ...post({ prefixes: [p_object_key] }, admin), method: "DELETE" });
  await rpc("complete_photo_deletion", { p_object_key }, admin);
}
