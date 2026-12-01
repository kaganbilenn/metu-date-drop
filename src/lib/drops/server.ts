import type { SupabaseClient } from "@supabase/supabase-js";
import type { WeeklyDrop } from "./weekly";

export async function readWeeklyDrops(client: SupabaseClient, campus: string): Promise<WeeklyDrop[]> {
  const { data, error } = await client.rpc("get_my_weekly_drops", { p_university: campus });
  if (error) throw Error("Could not read weekly drops");
  return data;
}
