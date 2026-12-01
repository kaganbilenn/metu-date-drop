"use client";

import { useEffect, useState, type ReactNode } from "react";
import { useFormStatus } from "react-dom";
import { useRouter } from "next/navigation";
import { dashboardCopy } from "@/lib/drops/copy";
import { countdownText } from "@/lib/drops/weekly";

const checkResultsIntervalMs = 15000;

export function DropClock({ deadline, serverNow, label, time, watchResults, children }: {
  deadline: string | null;
  serverNow: string;
  label?: string;
  time?: string;
  watchResults: boolean;
  children?: ReactNode;
}) {
  const router = useRouter();
  const duration = deadline === null ? null : Math.max(0, Date.parse(deadline) - Date.parse(serverNow));
  const [seconds, setSeconds] = useState(() => duration === null ? null : Math.ceil(duration / 1000));

  useEffect(() => {
    if (duration === null) {
      if (!watchResults) return;
      const poll = window.setTimeout(() => router.refresh(), checkResultsIntervalMs);
      return () => window.clearTimeout(poll);
    }

    const started = performance.now();
    const tick = window.setInterval(() => {
      const remaining = Math.max(0, duration - (performance.now() - started));
      setSeconds(Math.ceil(remaining / 1000));
      if (remaining === 0) {
        window.clearInterval(tick);
        router.refresh();
      }
    }, 250);
    return () => window.clearInterval(tick);
  }, [duration, router, watchResults]);

  return (
    <>
      {seconds !== null && (
        <div className="rounded-xl bg-drop-surface px-3 py-3 text-sm">
          <p className="font-medium">{label}</p>
          <p data-testid="drop-countdown" className="mt-1 font-semibold tabular-nums text-drop-ink">
            {seconds === 0 ? dashboardCopy.refreshing : countdownText(seconds)}
          </p>
          <p className="mt-1 text-xs text-profile-muted"><time dateTime={deadline ?? undefined}>{time}</time></p>
        </div>
      )}
      {children && <fieldset disabled={seconds === 0}>{children}</fieldset>}
    </>
  );
}

export function JoinButton({ joined }: { joined: boolean }) {
  const { pending } = useFormStatus();
  return (
    <button type="submit" disabled={pending} className={`profile-button w-full ${joined ? "" : "profile-primary"}`}>
      {pending ? dashboardCopy.pending : joined ? dashboardCopy.withdraw : dashboardCopy.join}
    </button>
  );
}

export function DashboardRetry() {
  const router = useRouter();
  return <button type="button" className="profile-button" onClick={() => router.refresh()}>{dashboardCopy.retry}</button>;
}
