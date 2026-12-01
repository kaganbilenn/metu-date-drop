import { createClient } from "@supabase/supabase-js";
import { photoBucket, profilePhotoLimits, uuidPattern } from "@/lib/profile/photo-limits";
import { PhotoInputError, sanitizePhoto } from "@/lib/profile/photos";
import { createRequestAuthClient } from "@/lib/supabase/server";

export const runtime = "nodejs";

function reply(status: number, id?: string) {
  return Response.json(id ? { id } : {}, { status, headers: { "Cache-Control": "private, no-store" } });
}

export async function POST(request: Request, { params }: { params: Promise<{ universityId: string }> }) {
  const origin = request.headers.get("origin");
  if (!origin || origin !== process.env.AUTH_APP_ORIGIN) return reply(403);
  const { universityId } = await params;
  if (!uuidPattern.test(universityId)) return reply(404);

  const auth = await createRequestAuthClient(true);
  const serviceKey = process.env.SUPABASE_SERVICE_ROLE_KEY;
  const supabaseUrl = process.env.NEXT_PUBLIC_SUPABASE_URL;
  if (!auth || !serviceKey || !supabaseUrl) return reply(503);
  const { data: { user }, error: authError } = await auth.auth.getUser();
  if (authError || !user) return reply(401);
  const { data: membership, error: membershipError } = await auth.from("student_memberships")
    .select("university_id").eq("user_id", user.id).eq("university_id", universityId)
    .eq("state", "active").maybeSingle();
  if (membershipError || !membership) return reply(403);

  if (Number(request.headers.get("content-length")) > profilePhotoLimits.uploadBytes) return reply(413);
  const admin = createClient(supabaseUrl, serviceKey, {
    auth: { autoRefreshToken: false, persistSession: false },
    global: { fetch: (resource, init) => fetch(resource, { ...init, cache: "no-store", signal: AbortSignal.timeout(15000) }) },
  });
  const owner = { p_university: universityId, p_user: user.id };
  const { data: key, error: reservationError } = await admin.rpc("reserve_profile_photo", owner);
  if (reservationError || typeof key !== "string") {
    return reply(reservationError?.code === "23514" ? 409 : reservationError?.code === "42501" ? 403 : 503);
  }

  const operation = { ...owner, p_object_key: key };
  let image: Buffer;
  try {
    image = await sanitizePhoto(request);
  } catch (error) {
    await admin.rpc("cancel_profile_photo", operation);
    return reply(error instanceof PhotoInputError ? error.status : 400);
  }
  const { error: uploadError } = await admin.storage.from(photoBucket).upload(key, image, {
    contentType: "image/jpeg", upsert: false, cacheControl: "0",
  });
  if (!uploadError) {
    const { error } = await admin.rpc("finish_profile_photo", operation);
    if (!error) return reply(201, key);
  }
  // If a reply was lost after finalization, the lease is already gone. Cleanup will leave that photo alone.
  await admin.rpc("cancel_profile_photo", operation);
  return reply(503);
}
