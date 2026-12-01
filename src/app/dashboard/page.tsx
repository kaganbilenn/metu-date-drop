import { Suspense } from "react";
import type { SupabaseClient } from "@supabase/supabase-js";
import { logout } from "@/app/auth-actions";
import { DropCard } from "@/components/dashboard/drop-card";
import DashboardLoading from "@/components/dashboard/loading";
import { DashboardRetry } from "@/components/dashboard/live-controls";
import { ProfileSummary } from "@/components/dashboard/profile-summary";
import { dashboardCopy, dropNotices } from "@/lib/drops/copy";
import { readWeeklyDrops } from "@/lib/drops/server";
import { readOnboarding, requireStudent } from "@/lib/profile/server";

async function DashboardContent({ client, campus, notice }: { client: SupabaseClient; campus: string; notice?: string }) {
  const [drops, profile] = await Promise.allSettled([readWeeklyDrops(client, campus), readOnboarding(client, campus)]);

  return (
    <main className="min-h-dvh bg-profile-surface px-4 pb-24 pt-6 text-stone-950 sm:px-6 sm:pb-10 sm:pt-10">
      <div className="mx-auto max-w-4xl space-y-6">
        <header className="flex flex-wrap items-center justify-between gap-3">
          <h1 className="text-2xl font-semibold tracking-tight sm:text-3xl">{dashboardCopy.title}</h1>
          <form action={logout} id="sign-out"><button className="profile-button">{dashboardCopy.logout}</button></form>
        </header>
        {notice && <p role="status" className="profile-panel text-sm">{notice}</p>}
        <section id="weekly-drops" className="scroll-mt-5 space-y-3" aria-labelledby="drops-heading">
          <h2 id="drops-heading" className="text-lg font-semibold">{dashboardCopy.weekly}</h2>
          {drops.status === "fulfilled" ? (
            <div className="grid gap-3 sm:grid-cols-2">
              {drops.value.map((drop) => <DropCard key={drop.mode} drop={drop} campus={campus} />)}
            </div>
          ) : (
            <div role="alert" className="profile-panel flex flex-wrap items-center justify-between gap-3 text-sm">
              <p>{dashboardCopy.unavailable}</p><DashboardRetry />
            </div>
          )}
        </section>
        <ProfileSummary campus={campus} state={profile.status === "fulfilled" ? profile.value : null}
          failed={profile.status === "rejected"} />
      </div>
      <nav aria-label={dashboardCopy.navigation}
        className="fixed inset-x-0 bottom-0 z-10 flex justify-center gap-2 border-t border-profile-border bg-white px-4 pt-2 pb-[max(0.5rem,env(safe-area-inset-bottom))] sm:hidden">
        <a className="profile-button flex-1" href="#weekly-drops">{dashboardCopy.weekly}</a>
        <a className="profile-button flex-1" href="#profile-status">{dashboardCopy.profile}</a>
      </nav>
    </main>
  );
}

export default async function DashboardPage({ searchParams }: { searchParams: Promise<{ campus?: string; notice?: string }> }) {
  const params = await searchParams;
  const { client, campus } = await requireStudent(typeof params.campus === "string" ? params.campus : undefined);
  return (
    <Suspense fallback={<DashboardLoading />}>
      <DashboardContent client={client} campus={campus} notice={dropNotices.get(params.notice ?? "")} />
    </Suspense>
  );
}
