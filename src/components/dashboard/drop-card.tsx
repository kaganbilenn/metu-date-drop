import { setWeeklyParticipation } from "@/app/drop-actions";
import { dashboardCopy, modeCopy, stateCopy } from "@/lib/drops/copy";
import { deadlineText, dropWindowOpen, type WeeklyDrop } from "@/lib/drops/weekly";
import { DropClock, JoinButton } from "./live-controls";

export function DropCard({ drop, campus }: { drop: WeeklyDrop; campus: string }) {
  const mode = modeCopy[drop.mode];
  const status = stateCopy[drop.state];
  const open = dropWindowOpen(drop.state);
  const canChange = open && drop.cycle_id && (drop.joined || drop.eligibility_resolved);
  return (
    <article data-mode={drop.mode} data-state={drop.state}
      className="profile-panel group space-y-4 border-t-4 border-t-drop-date data-[mode=friend]:border-t-drop-friend">
      <div className="space-y-2">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <h3 className="text-xl font-semibold tracking-tight">{mode.name}</h3>
          <span className="rounded-full bg-drop-surface px-3 py-1 text-xs font-semibold text-drop-ink">{status.label}</span>
        </div>
        <p className="text-sm text-profile-muted">{mode.description}</p>
        {drop.is_test && <p className="text-xs font-medium text-profile-muted">{dashboardCopy.test}</p>}
      </div>
      {status.detail && <p className="text-sm text-profile-muted">{status.detail}</p>}
      {open && !drop.eligibility_resolved && <p className="text-sm text-profile-muted">{dashboardCopy.unresolved}</p>}
      <DropClock key={`${drop.cycle_id}:${drop.server_now}:${drop.state}`}
        deadline={drop.deadline} serverNow={drop.server_now} label={status.deadline}
        time={drop.deadline ? deadlineText(drop.deadline, drop.time_zone) : undefined}
        watchResults={drop.state === "awaiting_results"}>
        {canChange && (
          <form action={setWeeklyParticipation} className="mt-3" id={`participation-${drop.mode}`}>
            <input type="hidden" name="campus" value={campus} />
            <input type="hidden" name="cycle" value={drop.cycle_id ?? ""} />
            <input type="hidden" name="intent" value={drop.joined ? "withdraw" : "join"} />
            <JoinButton joined={drop.joined} />
          </form>
        )}
      </DropClock>
    </article>
  );
}
