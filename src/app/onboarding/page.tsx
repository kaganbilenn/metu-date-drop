import { redirect } from "next/navigation";
import { logout } from "@/app/auth-actions";
import { hasActiveMembership } from "@/lib/supabase/auth";
import { createRequestAuthClient } from "@/lib/supabase/server";

export default async function OnboardingPage() {
  const client = await createRequestAuthClient();
  if (!client) {
    redirect("/login");
  }

  const { data: { user }, error } = await client.auth.getUser();
  if (error || !user) {
    redirect("/login");
  }
  if (!(await hasActiveMembership(client, user.id))) {
    redirect("/login?notice=membership");
  }

  return (
    <main className="grid min-h-dvh place-items-center bg-stone-100 px-5 py-10 text-stone-950">
      <section className="w-full max-w-md rounded-2xl border border-stone-200 bg-white p-6 sm:p-9">
        <h1 className="text-3xl font-semibold tracking-tight">Öğrenci hesabın doğrulandı</h1>
        <p className="mt-3 text-sm leading-6 text-stone-600">Profil oluşturma pilotun sonraki aşamasında açılacak.</p>
        <form action={logout} className="mt-7">
          <button className="w-full rounded-lg border border-stone-400 px-4 py-3 font-medium hover:bg-stone-100">Çıkış yap</button>
        </form>
      </section>
    </main>
  );
}
