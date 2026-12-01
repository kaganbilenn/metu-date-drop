import { NextResponse, type NextRequest } from "next/server";
import { createAuthClient } from "@/lib/supabase/auth";

export async function proxy(request: NextRequest) {
  let response = NextResponse.next({ request });
  if (["/onboarding", "/profile", "/dashboard"].includes(request.nextUrl.pathname)) {
    const auth = createAuthClient({
      getAll: () => request.cookies.getAll(),
      setAll: (updates, headers) => {
        for (const { name, value } of updates) {
          request.cookies.set(name, value);
        }
        response = NextResponse.next({ request });
        for (const { name, value, options } of updates) {
          response.cookies.set(name, value, options);
        }
        for (const [name, value] of Object.entries(headers)) {
          response.headers.set(name, value);
        }
      },
    });
    if (auth) {
      await auth.auth.getClaims();
    }
  }

  response.headers.set("Cache-Control", "private, no-store");
  return response;
}

export const config = { matcher: ["/login", "/verify", "/onboarding", "/profile", "/dashboard"] };
