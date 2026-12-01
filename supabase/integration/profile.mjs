import assert from "node:assert/strict";
import { randomInt, randomUUID } from "node:crypto";
import { spawnSync } from "node:child_process";
import sharp from "sharp";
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
const accounts = [];
const bucket = admin.storage.from("profile-photos");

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
  const { session } = ok(await client.auth.verifyOtp({ email, token: properties.email_otp, type: "email" }), "verify pilot fixture");
  const [membership] = ok(await client.from("student_memberships").select("university_id"), "pilot membership");
  return { client, user, token: session.access_token, campus: membership.university_id,
    cookie: () => [...cookies].map(([name, value]) => `${name}=${value}`).join("; ") };
}

async function appRequest(path, actor, options = {}) {
  const response = await fetch(new URL(path, app), {
    ...options, redirect: "manual", signal: AbortSignal.timeout(45000),
    headers: { Cookie: actor?.cookie() ?? "", ...options.headers },
  });
  return response;
}

function checkLocation(response, path, step) {
  assert.equal(response.status, 303);
  const location = new URL(response.headers.get("location"), app);
  assert.equal(location.pathname, path);
  if (step) assert.equal(location.searchParams.get("step"), step);
}

async function action(path, actionId, actor, fields, photo) {
  const page = await appRequest(path, actor);
  assert.equal(page.status, 200, `Form page ${path} unavailable`);
  const html = await page.text();
  const forms = html.match(/<form(?=\s|>)[\s\S]*?<\/form>/g) ?? [];
  const form = forms.find((candidate) => actionId
    ? candidate.includes(`id="${actionId}"`)
    : candidate.includes(`name="photo" value="${photo}"`) || (candidate.includes('name="photo"') && candidate.includes(`value="${photo}"`)));
  const actionKey = form?.match(/name="(\$ACTION_ID_[^"]+)"/)?.[1];
  assert.ok(actionKey, "Server action missing from the profile form");
  const body = new FormData();
  body.set(actionKey, "");
  for (const [key, value] of Object.entries(fields)) body.set(key, String(value));
  return appRequest(path, actor, { method: "POST", body, headers: { Origin: app.origin } });
}

async function state(actor) {
  return ok(await actor.client.rpc("get_my_onboarding", { p_university: actor.campus }), "read profile wizard");
}

function stepPath(actor, step, route = "/onboarding") {
  return `${route}?campus=${actor.campus}&step=${step}`;
}

async function save(actor, step, patch, route = "/onboarding", intent = "next") {
  const draft = await state(actor);
  const form = { campus: actor.campus, step, route, version: draft.id, revision: draft.revision, patch: JSON.stringify(patch), intent };
  return action(stepPath(actor, step, route), "profile-step", actor, form);
}

function upload(actor, image, campus = actor.campus, origin = app.origin) {
  return appRequest(`/api/profile-photos/${campus}`, actor,
    { method: "POST", headers: { Origin: origin, "Content-Type": "image/jpeg" }, body: image });
}

function photoRequest(actor, id, campus) {
  return appRequest(`/api/profile-photos/${campus}/${id}`, actor);
}

async function storedProfile(actor) {
  return ok(await actor.client.from("profiles").select("display_name,department,academic_year,bio,is_visible")
    .eq("university_id", actor.campus).eq("user_id", actor.user.id).maybeSingle(), "read published profile");
}

function cleanupPhotos() {
  const job = spawnSync(process.execPath, ["scripts/cleanup-profile-photos.mjs"], { env: process.env, encoding: "utf8" });
  assert.equal(job.status, 0, job.stderr);
}

try {
  const guest = await appRequest("/dashboard");
  assert.equal(guest.status, 307);
  assert.equal(new URL(guest.headers.get("location"), app).pathname, "/login");
  const owner = await student();
  const viewer = await student();
  const campus = owner.campus;

  const first = await state(owner);
  assert.deepEqual(first.progress.visible, ["identity", "photos", "interests", "about"]);
  assert.equal(first.progress.complete, false);
  assert.equal((await appRequest("/dashboard", owner)).status, 200, "Incomplete dashboard must remain accessible");
  const unauthorized = await owner.client.rpc("get_my_onboarding", { p_university: randomUUID() });
  assert.equal(unauthorized.error?.code, "42501");

  checkLocation(await save(owner, "identity", { display_name: "Pilot fixture", department: "Deneme bölümü", academic_year: "prep" }), "/onboarding", "photos");
  const draftPage = await appRequest(stepPath(owner, "identity"), owner);
  assert.match(await draftPage.text(), /Deneme bölümü/);
  assert.equal((await state(owner)).answers.academic_year.value, "prep");
  assert.equal(await storedProfile(owner), null, "Saving a draft may not publish");
  assert.deepEqual((await state(viewer)).answers, {});

  const draft = await state(owner);
  const injected = await owner.client.rpc("save_onboarding_step", {
    p_university: campus, p_version: draft.id, p_revision: draft.revision, p_step: "identity",
    p_patch: { display_name: "Injected", is_visible: true },
  });
  assert.equal(injected.error?.code, "22023");
  const directWrite = await owner.client.from("profiles").update({ is_visible: true }).eq("user_id", owner.user.id);
  assert.ok(directWrite.error, "Direct table writes must stay denied");
  const invalid = await save(owner, "about", { bio: "x".repeat(draft.limits.max_bio + 1) });
  assert.equal(new URL(invalid.headers.get("location"), app).searchParams.get("notice"), "invalid");

  const source = sharp({ create: { width: 120, height: 70, channels: 3, background: "#327c69" } });
  const input = await source.withExif({ IFD0: { ImageDescription: "metadata fixture" } }).jpeg().toBuffer();
  assert.ok((await sharp(input).metadata()).exif);
  assert.equal((await upload(owner, input, campus, "https://outside.example")).status, 403);
  assert.equal((await upload(owner, input, randomUUID())).status, 403);
  assert.equal((await upload(owner, Buffer.from("<svg></svg>"))).status, 415);
  assert.equal((await upload(owner, Buffer.alloc(4 * 1024 * 1024))).status, 413);
  const oversized = await sharp({ create: { width: 6001, height: 1, channels: 3, background: "white" } }).png().toBuffer();
  assert.equal((await upload(owner, oversized)).status, 415);

  const firstPhoto = await upload(owner, input);
  assert.equal(firstPhoto.status, 201);
  const { id } = await firstPhoto.json();
  const privatePhoto = await photoRequest(owner, id, campus);
  assert.equal(privatePhoto.status, 200);
  assert.match(privatePhoto.headers.get("cache-control"), /no-store/);
  assert.equal(privatePhoto.headers.get("content-type"), "image/jpeg");
  assert.equal(privatePhoto.headers.get("location"), null);
  const reencoded = await sharp(Buffer.from(await privatePhoto.arrayBuffer())).metadata();
  assert.equal(reencoded.exif, undefined);
  assert.equal(reencoded.format, "jpeg");
  assert.deepEqual([reencoded.width, reencoded.height], [120, 70]);
  assert.equal((await photoRequest(viewer, id, campus)).status, 404);
  assert.equal((await photoRequest(null, id, campus)).status, 401);
  const directKey = randomUUID();
  assert.ok((await owner.client.storage.from("profile-photos").upload(directKey, input, { contentType: "image/jpeg" })).error);
  assert.ok((await owner.client.storage.from("profile-photos").createSignedUploadUrl(directKey)).error);
  assert.ok((await owner.client.storage.from("profile-photos").createSignedUrl(id, 30)).error);
  assert.ok((await owner.client.rpc("reserve_profile_photo", { p_university: campus, p_user: owner.user.id })).error);

  const parallel = await Promise.all(Array.from({ length: 6 }, () => upload(owner, input)));
  assert.equal(parallel.filter(({ status }) => status === 201).length, 3, "Concurrent uploads must respect the four-photo limit");
  assert.equal(parallel.filter(({ status }) => status === 409).length, 3);
  const photos = (await state(owner)).photos;
  assert.equal(photos.length, 4);
  assert.ok(photos.every(({ published }) => !published));
  const badReorder = await viewer.client.rpc("reorder_my_profile_photos", { p_university: campus, p_objects: [id] });
  assert.equal(badReorder.error?.code, "22023");
  ok(await viewer.client.rpc("remove_profile_photo", { p_university: campus, p_object_key: id }), "unauthorized removal has no effect");
  assert.equal((await photoRequest(owner, id, campus)).status, 200);

  const move = await action(stepPath(owner, "photos"), null, owner,
    { campus, step: "photos", route: "/onboarding", photo: id, operation: "down" }, id);
  checkLocation(move, "/onboarding", "photos");
  assert.equal((await state(owner)).photos[1].id, id);

  const secondDraft = await state(owner);
  const interests = secondDraft.steps.find(({ id: stepId }) => stepId === "interests").questions[0].options;
  checkLocation(await save(owner, "interests", { interests: interests.slice(0, 3).map((option) => option.id) }), "/onboarding", "about");
  checkLocation(await save(owner, "about", { bio: "Taslak biyografi" }), "/onboarding", "__preview");
  const preview = await (await appRequest(stepPath(owner, "__preview"), owner)).text();
  for (const expected of ["Pilot fixture", "Deneme bölümü", "Hazırlık", "Taslak biyografi", interests[0].label]) {
    assert.ok(preview.includes(expected), "Preview must reflect the publish projection");
  }
  const final = await state(owner);
  assert.equal(final.progress.complete, true);
  assert.equal((await storedProfile(owner)).display_name, null);
  checkLocation(await action(stepPath(owner, "__preview"), "publish-profile", owner, {
    campus, step: "__preview", route: "/onboarding", version: final.id, revision: final.revision,
  }), "/dashboard");
  assert.deepEqual(await storedProfile(owner), {
    display_name: "Pilot fixture", department: "Deneme bölümü", academic_year: "Hazırlık",
    bio: "Taslak biyografi", is_visible: true,
  });
  const publicOrder = ok(await owner.client.from("profile_photos").select("object_key").order("position"), "published photo order");
  assert.equal(publicOrder[1].object_key, id);

  checkLocation(await save(owner, "about", { bio: "Yeni özel taslak" }, "/profile", "stay"), "/profile", "about");
  assert.equal((await storedProfile(owner)).bio, "Taslak biyografi", "Draft edits cannot overwrite the published bio");
  assert.equal((await state(owner)).answers.bio.value, "Yeni özel taslak");
  const edited = await state(owner);
  checkLocation(await action(stepPath(owner, "__preview", "/profile"), "publish-profile", owner, {
    campus, step: "__preview", route: "/profile", version: edited.id, revision: edited.revision,
  }), "/dashboard");
  assert.equal((await storedProfile(owner)).bio, "Yeni özel taslak");

  checkLocation(await action(stepPath(owner, "photos", "/profile"), null, owner,
    { campus, step: "photos", route: "/profile", photo: id, operation: "delete" }, id), "/profile", "photos");
  assert.equal((await photoRequest(owner, id, campus)).status, 404);
  cleanupPhotos();
  assert.ok((await bucket.download(id)).error, "Storage object must be removed by the cleanup worker");
  console.log("Profile draft, preview, publication, photo validation, concurrency and cleanup passed.");
} finally {
  for (const id of accounts) {
    ok(await admin.rpc("prepare_account_deletion", { p_user: id, p_case_disposition: "erase" }), "delete profile fixtures");
    ok(await admin.auth.admin.deleteUser(id), "remove Auth fixtures");
  }
  cleanupPhotos();
}
