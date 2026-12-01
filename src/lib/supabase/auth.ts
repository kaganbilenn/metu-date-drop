import { createServerClient, type CookieMethodsServer } from "@supabase/ssr";
import type { SupabaseClient } from "@supabase/supabase-js";

export const authCookieName = "metu-auth";
export const pendingEmailCookie = "metu-pending-email";

export function authCookieOptions() {
  const origin = process.env.AUTH_APP_ORIGIN;
  const localHttp = origin === "http://127.0.0.1:3210" || origin === "http://localhost:3210";
  return { httpOnly: true, sameSite: "lax" as const, path: "/", secure: !localHttp };
}

export function createAuthClient(cookies: CookieMethodsServer) {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const key = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;
  if (!url || !key) {
    return null;
  }

  return createServerClient(url, key, {
    cookieOptions: { ...authCookieOptions(), name: authCookieName },
    cookies,
    global: { fetch: (resource, init) => fetch(resource, { ...init, cache: "no-store" }) },
  });
}

export async function hasActiveMembership(client: SupabaseClient, userId: string) {
  const { data, error } = await client
    .from("student_memberships")
    .select("university_id")
    .eq("user_id", userId)
    .eq("state", "active")
    .limit(1)
    .maybeSingle();

  return !error && data !== null;
}
