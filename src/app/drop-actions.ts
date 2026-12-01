"use server";

import { redirect } from "next/navigation";
import { profileHref } from "@/lib/profile/onboarding";
import { uuidPattern } from "@/lib/profile/photo-limits";
import { requireStudent } from "@/lib/profile/server";

export async function setWeeklyParticipation(form: FormData) {
  const campus = form.get("campus");
  const cycle = form.get("cycle");
  const intent = form.get("intent");
  if (typeof campus !== "string" || !uuidPattern.test(campus)) redirect("/dashboard");
  if (typeof cycle !== "string" || !uuidPattern.test(cycle) || (intent !== "join" && intent !== "withdraw")) {
    redirect(profileHref("/dashboard", campus, undefined, "drop-error"));
  }

  const { client } = await requireStudent(campus, true);
  const { error } = await client.rpc("set_cycle_opt_in", {
    p_university: campus, p_cycle: cycle, p_enabled: intent === "join",
  });
  const notice = !error ? (intent === "join" ? "drop-joined" : "drop-withdrawn")
    : error.code === "55000" ? "drop-closed"
      : error.code === "23514" ? "drop-unresolved" : "drop-error";
  redirect(profileHref("/dashboard", campus, undefined, notice));
}
