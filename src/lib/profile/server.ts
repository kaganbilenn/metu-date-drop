import { notFound, redirect } from "next/navigation";
import type { SupabaseClient } from "@supabase/supabase-js";
import { createRequestAuthClient } from "@/lib/supabase/server";
import type { OnboardingState } from "./onboarding";
import { uuidPattern } from "./photo-limits";

export async function requireStudent(campus?: string, writable = false) {
  if (campus && !uuidPattern.test(campus)) notFound();

  const client = await createRequestAuthClient(writable);
  if (!client) redirect("/login");
  const { data: { user }, error: authError } = await client.auth.getUser();
  if (authError || !user) redirect("/login");

  let query = client.from("student_memberships").select("university_id").eq("user_id", user.id).eq("state", "active");
  if (campus) query = query.eq("university_id", campus);
  const { data, error } = await query.order("university_id").limit(1).maybeSingle();
  if (error || !data) {
    if (campus) notFound();
    redirect("/login?notice=membership");
  }

  return { client, campus: data.university_id as string };
}

export async function readOnboarding(client: SupabaseClient, campus: string): Promise<OnboardingState | null> {
  const { data, error } = await client.rpc("get_my_onboarding", { p_university: campus });
  if (error) throw Error("Could not read onboarding");
  return data;
}
