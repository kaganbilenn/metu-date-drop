export type DropMode = "date" | "friend";
export type DropState = "upcoming" | "open" | "joined" | "closed" | "awaiting_results" | "revealed" | "no_cycle";

export type WeeklyDrop = {
  mode: DropMode;
  cycle_id: string | null;
  state: DropState;
  joined: boolean;
  is_test: boolean;
  eligibility_resolved: boolean;
  deadline: string | null;
  server_now: string;
  time_zone: string;
};

export function dropWindowOpen(state: DropState) {
  return state === "open" || state === "joined";
}

export function deadlineText(deadline: string, timeZone: string) {
  const options = { dateStyle: "medium", timeStyle: "short" } as const;
  const date = new Date(deadline);
  try {
    return new Intl.DateTimeFormat("tr-TR", { ...options, timeZone }).format(date);
  } catch {
    return new Intl.DateTimeFormat("tr-TR", { ...options, timeZone: "UTC" }).format(date) + " UTC";
  }
}

export function countdownText(seconds: number) {
  const days = Math.floor(seconds / 86400);
  const hours = Math.floor(seconds / 3600) % 24;
  const minutes = Math.floor(seconds / 60) % 60;
  const remainder = seconds % 60;
  return [days && `${days} g`, `${hours} sa`, `${minutes} dk`, `${remainder} sn`].filter(Boolean).join(" ");
}
