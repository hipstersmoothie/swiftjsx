// Control Center toggles (manifest.json "toggles"): water done today, flipped
// without opening the app.
import { defineToggles } from "swiftjsx";
import { useHabits, setCount, countOn } from "./store";
import { dayKey } from "./dates";

const done = (id: string) => {
  const { habits, logs } = useHabits.getState();
  const habit = habits.find((h) => h.id === id);
  return !!habit && countOn(logs, id, dayKey(Date.now())) >= habit.target;
};

const setDone = (id: string, on: boolean) => {
  const habit = useHabits.getState().habits.find((h) => h.id === id);
  if (habit) setCount(id, dayKey(Date.now()), on ? habit.target : 0);
};

export const toggles = defineToggles({
  water: { get: () => done("water"), set: (on) => setDone("water", on) },
});
