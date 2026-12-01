import { cookies } from "next/headers";
import { createAuthClient } from "./auth";

export async function createRequestAuthClient(writable = false) {
  const jar = await cookies();
  return createAuthClient({
    getAll: () => jar.getAll(),
    setAll: (updates) => {
      if (writable) {
        for (const { name, value, options } of updates) {
          jar.set(name, value, options);
        }
      }
    },
  });
}
