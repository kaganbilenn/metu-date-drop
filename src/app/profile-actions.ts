"use server";

import { redirect } from "next/navigation";
import { previewStep, profileHref } from "@/lib/profile/onboarding";
import { uuidPattern } from "@/lib/profile/photo-limits";
import { readOnboarding, requireStudent } from "@/lib/profile/server";

function formContext(form: FormData) {
  const campus = form.get("campus");
  const step = form.get("step");
  if (typeof campus !== "string" || !uuidPattern.test(campus)
    || typeof step !== "string" || !/^(?:[a-z][a-z0-9_]{0,47}|__preview)$/.test(step)) {
    redirect("/dashboard");
  }
  return { campus, step, route: form.get("route") === "/profile" ? "/profile" as const : "/onboarding" as const };
}

function draftVersion(form: FormData) {
  const version = form.get("version");
  const rawRevision = form.get("revision");
  const revision = Number(rawRevision);
  if (typeof version !== "string" || !uuidPattern.test(version) || typeof rawRevision !== "string"
    || !/^[0-9]+$/.test(rawRevision) || !Number.isSafeInteger(revision)) redirect("/dashboard");
  return { p_version: version, p_revision: revision };
}

export async function saveOnboardingStep(form: FormData) {
  const { campus, step, route } = formContext(form);
  const { client } = await requireStudent(campus, true);
  let patch: unknown;
  try {
    patch = JSON.parse(String(form.get("patch") ?? "{}"));
  } catch {
    redirect(profileHref(route, campus, step, "invalid"));
  }
  const { error } = await client.rpc("save_onboarding_step", {
    p_university: campus, ...draftVersion(form), p_step: step, p_patch: patch,
  });
  if (error) redirect(profileHref(route, campus, step, error.code === "40001" ? "stale" : "invalid"));
  if (form.get("intent") === "stay") redirect(profileHref(route, campus, step, "saved"));
  const latest = await readOnboarding(client, campus);
  const visible = latest?.progress.visible ?? [];
  redirect(profileHref(route, campus, visible[visible.indexOf(step) + 1] ?? previewStep));
}

export async function publishProfile(form: FormData) {
  const { campus, route } = formContext(form);
  const { client } = await requireStudent(campus, true);
  const { error } = await client.rpc("publish_my_profile", { p_university: campus, ...draftVersion(form) });
  if (error) redirect(profileHref(route, campus, previewStep, error.code === "40001" ? "stale" : "incomplete"));
  redirect(profileHref("/dashboard", campus, undefined, "published"));
}

export async function updateProfilePhoto(form: FormData) {
  const { campus, step, route } = formContext(form);
  const photo = form.get("photo");
  const operation = form.get("operation");
  if (typeof photo !== "string" || !uuidPattern.test(photo)) redirect(profileHref(route, campus, step, "invalid"));
  const { client } = await requireStudent(campus, true);
  if (operation === "delete") {
    const { error } = await client.rpc("remove_profile_photo", { p_university: campus, p_object_key: photo });
    redirect(profileHref(route, campus, step, error ? "invalid" : undefined));
  }
  if (operation !== "up" && operation !== "down") redirect(profileHref(route, campus, step, "invalid"));
  const state = await readOnboarding(client, campus);
  const order = state?.photos.map(({ id }) => id) ?? [];
  const index = order.indexOf(photo);
  const replacement = index + (operation === "up" ? -1 : 1);
  if (index < 0 || replacement < 0 || replacement >= order.length) redirect(profileHref(route, campus, step));
  [order[index], order[replacement]] = [order[replacement], order[index]];
  const { error } = await client.rpc("reorder_my_profile_photos", { p_university: campus, p_objects: order });
  redirect(profileHref(route, campus, step, error ? "stale" : undefined));
}
