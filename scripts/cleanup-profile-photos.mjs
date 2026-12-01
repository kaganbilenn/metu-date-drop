import { createClient } from "@supabase/supabase-js";

const { NEXT_PUBLIC_SUPABASE_URL: url, SUPABASE_SERVICE_ROLE_KEY: key } = process.env;
if (!url || !key) throw Error("Provide the Supabase URL and server-only key");
const admin = createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
const { data, error } = await admin.rpc("claim_profile_photo_cleanup", { p_limit: 100 });
if (error) throw Error("Could not read the photo cleanup queue");
if (data.length) {
  const { error: removal } = await admin.storage.from("profile-photos").remove(data.map(({ object_key }) => object_key));
  if (removal) throw Error("Storage deletion failed. The queue remains available for retry.");
  for (const { object_key } of data) {
    const { error: acknowledgment } = await admin.rpc("complete_photo_deletion", { p_object_key: object_key });
    if (acknowledgment) throw Error("Photo cleanup was not acknowledged. Remaining keys can be retried.");
  }
}
console.log(`Photo cleanup acknowledged for ${data.length} objects.`);
