export const dynamic = "force-dynamic";

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const imageTypes = new Set(["image/jpeg", "image/png", "image/webp", "image/avif", "image/gif"]);
const privateHeaders = {
  "Cache-Control": "private, no-store",
  "Vary": "Authorization",
  "X-Content-Type-Options": "nosniff",
};

function empty(status: number) {
  return new Response(null, { status, headers: privateHeaders });
}

export async function GET(
  request: Request,
  { params }: { params: Promise<{ universityId: string; photoId: string }> },
) {
  const authorization = request.headers.get("authorization");
  if (!authorization || !/^Bearer [^\s,]+$/i.test(authorization)) {
    return empty(401);
  }

  const { universityId, photoId } = await params;
  if (!uuid.test(universityId) || !uuid.test(photoId)) {
    return empty(404);
  }

  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const anonKey = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;
  const serviceKey = process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!url || !anonKey || !serviceKey) {
    return empty(503);
  }

  const signal = AbortSignal.any([request.signal, AbortSignal.timeout(15000)]);
  try {
    const access = await fetch(new URL("/rest/v1/rpc/authorize_profile_photo", url), {
      method: "POST",
      headers: { apikey: anonKey, authorization, "Content-Type": "application/json" },
      body: JSON.stringify({ p_university: universityId, p_object_key: photoId }),
      cache: "no-store",
      redirect: "error",
      signal,
    });
    if (access.status === 401) {
      return empty(401);
    }
    if (access.status === 403) {
      return empty(404);
    }
    if (!access.ok) {
      return empty(503);
    }
    if ((await access.json()) !== true) {
      return empty(404);
    }

    const photo = await fetch(
      new URL(`/storage/v1/object/authenticated/profile-photos/${photoId.toLowerCase()}`, url),
      {
        headers: { apikey: serviceKey, authorization: `Bearer ${serviceKey}` },
        cache: "no-store",
        redirect: "error",
        signal,
      },
    );
    const contentType = photo.headers.get("content-type")?.split(";")[0].trim();
    if (!photo.ok || !photo.body || !contentType || !imageTypes.has(contentType)) {
      await photo.body?.cancel();
      return empty(photo.status >= 500 ? 503 : 404);
    }

    return new Response(photo.body, {
      headers: { ...privateHeaders, "Content-Type": contentType },
    });
  } catch {
    return empty(503);
  }
}
