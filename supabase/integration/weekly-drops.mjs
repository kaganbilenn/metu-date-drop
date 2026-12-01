import assert from "node:assert/strict";
import { randomInt, randomUUID } from "node:crypto";
import { createClient } from "@supabase/supabase-js";
import { createServerClient } from "@supabase/ssr";

const app = new URL(process.env.AUTH_APP_ORIGIN ?? "http://127.0.0.1:3210");
const api = new URL(process.env.NEXT_PUBLIC_SUPABASE_URL ?? "http://127.0.0.1:54321");
for (const url of [app, api]) {
  assert.ok(url.protocol === "http:" && ["localhost", "127.0.0.1"].includes(url.hostname), "Use a disposable local stack");
}
const anon = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;
const service = process.env.SUPABASE_SERVICE_ROLE_KEY;
assert.ok(anon && service && anon !== service);
const admin = createClient(api.href, service, { auth: { autoRefreshToken: false, persistSession: false } });
const guest = createClient(api.href, anon, { auth: { autoRefreshToken: false, persistSession: false } });
const accounts = [];

function ok({ data, error }, label) {
  assert.ok(!error, `${label}: ${error?.message}`);
  return data;
}

async function student() {
  const email = `e${randomInt(100000, 1000000)}@metu.edu.tr`;
  const { user } = ok(await admin.auth.admin.createUser({ email, email_confirm: true }), "create pilot fixture");
  accounts.push(user.id);
  const { properties } = ok(await admin.auth.admin.generateLink({ type: "magiclink", email }), "issue test OTP");
  const cookies = new Map();
  const client = createServerClient(api.href, anon, {
    cookieOptions: { name: "metu-auth" },
    cookies: {
      getAll: () => Array.from(cookies, ([name, value]) => ({ name, value })),
      setAll: (changes) => {
        for (const { name, value } of changes) {
          if (value) cookies.set(name, value);
          else cookies.delete(name);
        }
      },
    },
  });
  ok(await client.auth.verifyOtp({ email, token: properties.email_otp, type: "email" }), "verify test OTP");
  const [membership] = ok(await client.from("student_memberships").select("university_id"), "pilot membership");
  return { client, user, pilot: membership.university_id,
    cookie: () => [...cookies].map(([name, value]) => `${name}=${value}`).join("; ") };
}

async function university(actors) {
  const id = randomUUID();
  ok(await admin.from("universities").insert({ id, slug: `weekly-test-${id}`, time_zone: "Europe/Istanbul",
    max_bio_length: 300, max_profile_photos: 4, max_profile_interests: 10 }), "create isolated campus");
  ok(await admin.from("university_email_domains").insert({ university_id: id, domain: "metu.edu.tr" }), "allow local fixture domain");
  for (const actor of actors) {
    ok(await admin.rpc("set_student_membership", { p_university: id, p_user: actor.user.id, p_state: "active" }), "assign local membership");
  }
  return id;
}

async function cycle(campus, mode, overrides = {}) {
  const now = Date.now();
  const timestamp = (offset) => new Date(now + offset).toISOString();
  const id = randomUUID();
  ok(await admin.from("matching_cycles").insert({
    id, university_id: campus, mode, week_of: timestamp(0).slice(0, 10),
    opens_at: timestamp(-60000), closes_at: timestamp(180000), reveals_at: timestamp(240000),
    accept_until: timestamp(300000), access_until: timestamp(360000), max_matches_per_student: 1,
    is_test: true, participation_requirements: [], ...overrides,
  }), "create test cycle");
  return id;
}

async function appRequest(path, actor, options = {}) {
  return fetch(new URL(path, app), {
    ...options, redirect: "manual", signal: AbortSignal.timeout(15000),
    headers: { Cookie: actor?.cookie() ?? "", ...options.headers },
  });
}
const pathFor = (campus) => `/dashboard?campus=${campus}`;

async function dashboard(actor, campus) {
  const response = await appRequest(pathFor(campus), actor);
  assert.equal(response.status, 200);
  assert.match(response.headers.get("cache-control") ?? "", /no-store/);
  return response.text();
}

async function submit(actor, campus, mode, cycleId, intent, staleForm) {
  const html = staleForm ?? await dashboard(actor, campus);
  const forms = html.match(/<form(?=\s|>)[\s\S]*?<\/form>/g) ?? [];
  const form = forms.find((candidate) => candidate.includes(`id="participation-${mode}"`));
  const key = form?.match(/name="(\$ACTION_ID_[^"]+)"/)?.[1];
  assert.ok(key, "Expected an authorized participation form");
  const body = new FormData();
  for (const [name, value] of Object.entries({ [key]: "", campus, cycle: cycleId, intent })) body.set(name, value);
  const response = await appRequest(pathFor(campus), actor, { method: "POST", body, headers: { Origin: app.origin } });
  assert.equal(response.status, 303);
  const target = new URL(response.headers.get("location"), app);
  assert.equal(target.pathname, "/dashboard");
  return target.searchParams.get("notice");
}

const readDrops = (actor, campus) => actor.client.rpc("get_my_weekly_drops", { p_university: campus });
const setOptIn = (client, campus, cycleId, enabled) => client.rpc("set_cycle_opt_in", {
  p_university: campus, p_cycle: cycleId, p_enabled: enabled,
});

try {
  const visitor = await appRequest("/dashboard");
  assert.equal(visitor.status, 307);
  assert.equal(new URL(visitor.headers.get("location"), app).pathname, "/login");
  const studentA = await student();
  const studentB = await student();
  const campusA = await university([studentA, studentB]);
  const campusB = await university([studentB]);

  const profile = ok(await studentA.client.rpc("get_my_onboarding", { p_university: studentA.pilot }), "read real onboarding data");
  assert.equal(profile.progress.complete, false);
  const pilotDashboard = await dashboard(studentA, studentA.pilot);
  assert.match(pilotDashboard, /Profilini daha sonra tamamlayabilirsin/);

  const date = await cycle(campusA, "date");
  const friend = await cycle(campusA, "friend");
  const unresolved = await cycle(campusB, "date", { participation_requirements: ["future_questionnaire"] });
  const html = await dashboard(studentA, campusA);
  assert.match(html, /Date Drop/);
  assert.match(html, /Friend Drop/);
  assert.match(html, /Yerel test döngüsü/);
  assert.match(html, /data-mode="date" data-state="open"/);
  assert.ok((await readDrops(studentA, campusB)).error);
  assert.ok((await setOptIn(studentA.client, campusB, unresolved, true)).error);
  assert.ok((await setOptIn(guest, campusA, date, true)).error);
  assert.ok((await guest.rpc("get_my_weekly_drops", { p_university: campusA })).error);

  assert.equal(await submit(studentA, campusA, "date", date, "join", html), "drop-joined");
  const duplicates = await Promise.all(Array.from({ length: 6 }, () => setOptIn(studentA.client, campusA, date, true)));
  for (const result of duplicates) ok(result, "concurrent duplicate join");
  const ds = ok(await readDrops(studentA, campusA), "read independent modes");
  assert.deepEqual(ds.map(({ mode, state }) => [mode, state]), [["date", "joined"], ["friend", "open"]]);
  const others = ok(await readDrops(studentB, campusA), "read another actor");
  assert.ok(others.every(({ joined }) => !joined));
  const rows = ok(await admin.from("cycle_opt_ins").select("user_id").eq("cycle_id", date), "count duplicate rows");
  assert.deepEqual(rows, [{ user_id: studentA.user.id }]);

  assert.equal(await submit(studentA, campusA, "friend", friend, "join"), "drop-joined");
  assert.equal(await submit(studentA, campusA, "date", date, "withdraw"), "drop-withdrawn");
  assert.deepEqual(ok(await readDrops(studentA, campusA), "read independent withdrawal").map(({ joined }) => joined), [false, true]);

  const unavailable = await dashboard(studentB, campusB);
  assert.match(unavailable, /Katılım koşulları henüz onaylanmadı/);
  assert.match(unavailable, /data-mode="friend" data-state="no_cycle"/);
  assert.doesNotMatch(unavailable, /id="participation-date"/);
  assert.equal((await setOptIn(studentB.client, campusB, unresolved, true)).error?.code, "23514");
  const now = Date.now();
  const closed = await cycle(campusB, "friend", {
    closes_at: new Date(now - 1000).toISOString(), reveals_at: new Date(now + 60000).toISOString(),
  });
  assert.match(await dashboard(studentB, campusB), /data-mode="friend" data-state="closed"/);
  assert.equal((await setOptIn(studentB.client, campusB, closed, true)).error?.code, "55000");
  const direct = await studentB.client.from("cycle_opt_ins").insert({
    university_id: campusB, cycle_id: unresolved, user_id: studentB.user.id, is_active: true,
  });
  assert.ok(direct.error);

  ok(await admin.rpc("set_student_membership", {
    p_university: campusA, p_user: studentA.user.id, p_state: "suspended",
  }), "suspend locally");
  assert.equal((await appRequest(pathFor(campusA), studentA)).status, 404);
  assert.equal((await readDrops(studentA, campusA)).error?.code, "42501");
  assert.equal((await setOptIn(studentA.client, campusA, friend, true)).error?.code, "42501");
  console.log("Weekly dashboard, separate modes, concurrent duplicates, and fail-closed participation passed.");
} finally {
  for (const id of accounts) {
    ok(await admin.rpc("prepare_account_deletion", { p_user: id, p_case_disposition: "erase" }), "clean up test membership");
    ok(await admin.auth.admin.deleteUser(id), "clean up test Auth user");
  }
}
