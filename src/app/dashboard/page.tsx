import Link from "next/link";
import { logout } from "@/app/auth-actions";
import { profileHref } from "@/lib/profile/onboarding";
import { readOnboarding, requireStudent } from "@/lib/profile/server";

export default async function DashboardPage({ searchParams }: { searchParams: Promise<{ campus?: string; notice?: string }> }) {
  const params = await searchParams;
  const { client, campus } = await requireStudent(typeof params.campus === "string" ? params.campus : undefined);
  const state = await readOnboarding(client, campus);

  return (
    <main className="min-h-dvh bg-profile-surface px-4 py-8 text-stone-950 sm:py-12">
      <section className="profile-panel mx-auto max-w-xl">
        <h1 className="text-2xl font-semibold tracking-tight">Kontrol paneli</h1>
        {params.notice === "published" && <p role="status" className="mt-3 text-sm text-profile-muted">Profilin yayımlandı.</p>}
        <p className="mt-4 text-sm text-profile-muted">
          {state ? `Profil tamamlama: ${state.progress.completed} / ${state.progress.total} gerekli alan.`
            : "Üniversiten için profil ayarları henüz açılmadı."}
        </p>
        <div className="mt-6 flex flex-wrap gap-3">
          {state && <Link className="profile-button profile-primary" href={profileHref("/profile", campus)}>Profilini düzenle</Link>}
          <form action={logout} id="sign-out"><button className="profile-button">Çıkış yap</button></form>
        </div>
      </section>
    </main>
  );
}
