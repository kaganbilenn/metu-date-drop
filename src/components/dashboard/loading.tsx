import { dashboardCopy } from "@/lib/drops/copy";

export default function DashboardLoading() {
  return (
    <main className="min-h-dvh bg-profile-surface px-4 py-8 text-stone-950" aria-busy="true">
      <div className="mx-auto max-w-4xl space-y-5">
        <h1 className="text-2xl font-semibold">{dashboardCopy.title}</h1>
        <p role="status" className="text-sm text-profile-muted">{dashboardCopy.loading}</p>
        <div aria-hidden="true" className="grid gap-3 sm:grid-cols-2">
          <div className="profile-panel h-40 motion-safe:animate-pulse" />
          <div className="profile-panel h-40 motion-safe:animate-pulse" />
        </div>
      </div>
    </main>
  );
}
