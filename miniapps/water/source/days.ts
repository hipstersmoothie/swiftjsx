import { format, subDays } from "date-fns";
import { collection, useCollection } from "swiftjsx";

export const GOAL = 8;
/** One look for the app and its widgets (docs "design": themes and scenes). */
export const look = { theme: "ocean", scene: "waves" } as const;

// One "day" record per day (manifest.json "data"), its id the day ("2026-12-14").
export const dayId = (date: Date | number) => format(date, "yyyy-MM-dd");

/** Adds to today's count from anywhere: the app, a widget's button, Siri. */
export function addGlasses(n: number) {
  const days = collection("day");
  const id = dayId(new Date());
  const glasses = Math.max(0, (days.get(id)?.value.glasses ?? 0) + n);
  days.put(id, { glasses });
  return glasses;
}

/** The day's count, the week up to it, and how many days in a row reached the goal. */
export function useDays(date: Date | number) {
  const days = useCollection("day");
  const on = (day: Date | number) => days.get(dayId(day))?.value.glasses ?? 0;
  const week = Array.from({ length: 7 }, (_, i) => {
    const day = subDays(date, 6 - i);
    return { id: dayId(day), letter: format(day, "EEEEE"), glasses: on(day) };
  });
  const glasses = on(date);
  // Today counts once it's done; until then the streak is the days before it.
  let streak = glasses >= GOAL ? 1 : 0;
  for (let back = 1; on(subDays(date, back)) >= GOAL; back++) streak++;
  return { glasses, week, streak, level: Math.min(glasses / GOAL, 1) };
}

export const inARow = (streak: number) => `${streak} ${streak === 1 ? "day" : "days"} in a row`;
