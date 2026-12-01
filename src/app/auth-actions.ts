"use server";

import { cookies } from "next/headers";
import { redirect } from "next/navigation";
import { authCookieName, authCookieOptions, hasActiveMembership, pendingEmailCookie } from "@/lib/supabase/auth";
import { createRequestAuthClient } from "@/lib/supabase/server";

function readEmail(formData: FormData) {
  const value = formData.get("email");
  const email = typeof value === "string" ? value.trim().toLowerCase() : "";
  return email.length <= 254 && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) ? email : null;
}

export async function requestCode(formData: FormData) {
  const email = readEmail(formData);
  if (!email) {
    redirect("/login?notice=email");
  }

  const client = await createRequestAuthClient(true);
  if (!client) {
    redirect("/login?notice=unavailable");
  }

  const { error } = await client.auth.signInWithOtp({ email });
  if (error) {
    if (error.status === 429) {
      redirect("/login?notice=rate");
    }
    if (error.status === 403) {
      redirect("/login?notice=eligibility");
    }
    redirect("/login?notice=unavailable");
  }

  (await cookies()).set(pendingEmailCookie, email, { ...authCookieOptions(), maxAge: 600 });
  redirect("/verify");
}

export async function verifyCode(formData: FormData) {
  const jar = await cookies();
  const email = jar.get(pendingEmailCookie)?.value;
  if (!email) {
    redirect("/login?notice=expired");
  }

  const token = formData.get("code");
  if (typeof token !== "string" || !/^[0-9]{6}$/.test(token.trim())) {
    redirect("/verify?notice=code");
  }

  const client = await createRequestAuthClient(true);
  if (!client) {
    redirect("/verify?notice=unavailable");
  }

  const { data, error } = await client.auth.verifyOtp({ email, token: token.trim(), type: "email" });
  if (error || !data.user || !data.session) {
    redirect(error?.status === 429 ? "/verify?notice=rate" : "/verify?notice=code");
  }

  jar.delete(pendingEmailCookie);
  if (!(await hasActiveMembership(client, data.user.id))) {
    await client.auth.signOut({ scope: "local" });
    redirect("/login?notice=membership");
  }

  redirect("/onboarding");
}

export async function logout() {
  const client = await createRequestAuthClient(true);
  if (client) {
    await client.auth.signOut({ scope: "local" });
  }
  const jar = await cookies();
  for (const { name } of jar.getAll()) {
    if (name === pendingEmailCookie || name === authCookieName || name.startsWith(`${authCookieName}.`)) {
      jar.set(name, "", { ...authCookieOptions(), maxAge: 0 });
    }
  }
  redirect("/login");
}
