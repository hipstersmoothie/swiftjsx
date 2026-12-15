// Habits and their check-ins are records of the "habit" and "checkin" types in
// manifest.json's "data", kept with useCollection: saved on the phone and synced
// to the person's atproto account. One check-in record per habit and day
// ("<habit id>.<day>"), so two devices checking in the same day edit one record.
// `useHabits(select)` turns them into the shapes the screens use.
import { useCollection, collection, type Item, type GadgetData } from "swiftjsx";
import { nanoid } from "nanoid";
import type { Day } from "date-fns";
import type { DayKey } from "./dates";
import type { Hex } from "./theme";
import { seed } from "./seed";

export type Schedule =
  | { kind: "daily" }
  /** On these weekdays (0 = Sunday). */
  | { kind: "weekdays"; days: number[] }
  /** Any N days a week. */
  | { kind: "weekly"; times: number };

export type Reminder = { hour: number; minute: number };

export type Habit = {
  id: string;
  name: string;
  icon: string;
  color: Hex;
  schedule: Schedule;
  /** Check-ins a day to complete it (8 glasses of water); 1 for yes/no habits. */
  target: number;
  /** What's counted ("glasses"), when target > 1. */
  unit: string;
  reminder: Reminder | null;
  /** The day it starts counting from. */
  createdAt: DayKey;
};

/** Check-ins per habit per day: logs[habitId][day] = count. */
export type Logs = Record<string, Record<DayKey, number>>;

export type State = { habits: Habit[]; logs: Logs };

// MARK: Records ↔ the app's shapes

function toHabit({ id, value: v }: Item<GadgetData["habit"]>): Habit {
  const schedule: Schedule =
    v.schedule.kind === "weekdays" ? { kind: "weekdays", days: v.schedule.days ?? [] }
    : v.schedule.kind === "weekly" ? { kind: "weekly", times: v.schedule.times ?? 1 }
    : { kind: "daily" };
  return { id, name: v.name, icon: v.icon, color: v.color as Hex, schedule, target: v.target, unit: v.unit, reminder: v.reminder ?? null, createdAt: v.createdAt };
}

function toRecord({ id: _, reminder, ...habit }: Habit, order: number): GadgetData["habit"] {
  return { ...habit, order, ...(reminder ? { reminder } : {}) };
}

function state(habits: Item<GadgetData["habit"]>[], checkins: Item<GadgetData["checkin"]>[]): State {
  const logs: Logs = {};
  for (const { value } of checkins) (logs[value.habitId] ??= {})[value.day] = value.count;
  return { habits: [...habits].sort((a, b) => a.value.order - b.value.order).map(toHabit), logs };
}

/** The habits and logs, live: `useHabits((s) => s.habits)`. */
export function useHabits<T>(select: (state: State) => T): T {
  return select(state(useCollection("habit").items, useCollection("checkin").items));
}

useHabits.getState = (): State => state(collection("habit").items, collection("checkin").items);

const checkinID = (habitId: string, day: DayKey) => `${habitId}.${day}`;

function write(next: State) {
  next.habits.forEach((habit, order) => collection("habit").put(habit.id, toRecord(habit, order)));
  for (const [habitId, days] of Object.entries(next.logs)) {
    for (const [day, count] of Object.entries(days)) collection("checkin").put(checkinID(habitId, day), { habitId, day, count });
  }
}

// First launch: the sample habits (fixed ids, so a second device merges). There's
// no environment to read the locale's first weekday from yet: Sunday weeks (they
// only decide which week a sample workout falls in).
if (collection("habit").items.length === 0 && !localStorage.getItem("seeded")) {
  localStorage.setItem("seeded", "1");
  write(seed(0));
}

// MARK: Actions

export type HabitInput = Omit<Habit, "id" | "createdAt">;

export function addHabit(input: HabitInput, today: DayKey): string {
  const id = nanoid(10);
  collection("habit").put(id, toRecord({ ...input, id, createdAt: today }, useHabits.getState().habits.length));
  return id;
}

export function updateHabit(id: string, input: HabitInput) {
  const item = collection("habit").get(id);
  if (!item) return;
  collection("habit").put(id, toRecord({ ...toHabit(item), ...input }, item.value.order));
  // A lower target leaves old days over it: clamp them, so stats stay sane.
  for (const checkin of collection("checkin").items.filter((c) => c.value.habitId === id && c.value.count > input.target)) {
    collection("checkin").update(checkin.id, { count: input.target });
  }
}

export function deleteHabit(id: string) {
  collection("habit").remove(id);
  for (const checkin of collection("checkin").items.filter((c) => c.value.habitId === id)) collection("checkin").remove(checkin.id);
}

export function moveHabits(from: number[], to: number) {
  const habits = useHabits.getState().habits;
  const moving = from.map((i) => habits[i]);
  const kept = habits.filter((_, i) => !from.includes(i));
  const before = from.filter((i) => i < to).length;
  kept.splice(to - before, 0, ...moving);
  kept.forEach((habit, order) => collection("habit").update(habit.id, { order }));
}

/** Set a day's count (clamped to 0…target). */
export function setCount(id: string, day: DayKey, count: number) {
  const habit = collection("habit").get(id);
  if (!habit) return;
  const next = Math.max(0, Math.min(habit.value.target, Math.round(count)));
  if (next === 0) collection("checkin").remove(checkinID(id, day));
  else collection("checkin").put(checkinID(id, day), { habitId: id, day, count: next });
}

export const countOn = (logs: Logs, id: string, day: DayKey) => logs[id]?.[day] ?? 0;

/** Start over with the sample habits (Settings → Reset). */
export function resetToSample(weekStartsOn: Day) {
  for (const item of collection("habit").items) collection("habit").remove(item.id);
  for (const item of collection("checkin").items) collection("checkin").remove(item.id);
  write(seed(weekStartsOn));
}
