import Link from "next/link";
import { dashboardCopy } from "@/lib/drops/copy";
import { profileHref, type OnboardingState } from "@/lib/profile/onboarding";
import { DashboardRetry } from "./live-controls";

export function ProfileSummary({ state, campus, failed }: {
  state: OnboardingState | null; campus: string; failed: boolean;
}) {
  return (
    <section id="profile-status" className="profile-panel scroll-mt-5" aria-labelledby="profile-heading">
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div>
          <h2 id="profile-heading" className="text-lg font-semibold">{dashboardCopy.profile}</h2>
          <p className="mt-2 text-sm text-profile-muted">
            {failed ? dashboardCopy.profileUnavailable : !state ? dashboardCopy.profileNotConfigured
              : state.progress.complete ? dashboardCopy.complete : dashboardCopy.incomplete}
          </p>
        </div>
        {failed && <DashboardRetry />}
        {state && <Link className="profile-button" href={profileHref("/profile", campus)}>{dashboardCopy.profileEdit}</Link>}
      </div>
      {state && (
        <div className="mt-4 space-y-2">
          <progress aria-label={dashboardCopy.profile} value={state.progress.completed} max={state.progress.total}
            className="block h-2 w-full accent-profile-accent" />
          <p className="text-sm tabular-nums text-profile-muted">{state.progress.completed} / {state.progress.total} gerekli alan</p>
        </div>
      )}
    </section>
  );
}
