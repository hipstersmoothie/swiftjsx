// The Home Screen widget (manifest.json "widgets"): today's habits as rings you
// tap to check in, and on the large one, the last four months. It reads the same
// records the app does, and a tap runs `check` below in the app.
import {
  VStack, HStack, ZStack, Text, Image, Spacer, Circle, Canvas, RoundedRectangle, WidgetButton, defineWidgets, type WidgetProps,
} from "swiftjsx";
import { startOfTomorrow } from "date-fns";
import { useHabits, setCount, countOn, type Habit, type Logs } from "./store";
import { addDayKeys, dayKey, parseDay, useWeekStartsOn, weekDays, weekStartKey, weekdayName, type DayKey } from "./dates";
import { dayProgress, doneOn, fractionOn, listedOn, streaks, streakText } from "./stats";

const FLAME = "#ff7a3d";
const fill = { maxWidth: "infinity", maxHeight: "infinity", alignment: "topLeading" } as const;
const round = (size: number, weight: "semibold" | "bold" | "heavy" | "black" = "bold") => ({ size, weight, design: "rounded" }) as const;

function Ring({ fraction, color, size, width }: { fraction: number; color: string; size: number; width: number }) {
  const frame = { width: size - width, height: size - width };
  return (
    <ZStack frame={{ width: size, height: size }}>
      <Circle stroke={`${color}/25` as "#fff"} lineWidth={width} frame={frame} />
      {fraction > 0 ? <Circle stroke={color as "#fff"} lineWidth={width} trim={[0, fraction]} rotation={-90} frame={frame} /> : null}
    </ZStack>
  );
}

/** A habit's ring: tap to check in. Done, it's a full disc. */
function HabitRing({ habit, logs, today, size }: { habit: Habit; logs: Logs; today: DayKey; size: number }) {
  const count = countOn(logs, habit.id, today);
  const done = count >= habit.target;
  return (
    <VStack spacing={5} frame={{ maxWidth: "infinity" }}>
      <WidgetButton intent={{ action: "check", args: { id: habit.id } }} buttonStyle="plain" accessibilityLabel={`${habit.name}, ${count} of ${habit.target}`}>
        <ZStack>
          {done ? <ZStack frame={{ width: size, height: size }}><Circle fill={habit.color} frame={{ width: size * 0.9, height: size * 0.9 }} /></ZStack>
            : <Ring fraction={fractionOn(habit, logs, today)} color={habit.color} size={size} width={size * 0.12} />}
          <Image systemName={done ? "checkmark" : habit.icon} font={{ size: size * 0.34, weight: "bold" }} foregroundStyle={done ? "#17110d" : habit.color} />
        </ZStack>
      </WidgetButton>
      <Text font={round(12, "semibold")} lineLimit={1} minimumScaleFactor={0.8}>{habit.name.split(" ").slice(0, 2).join(" ")}</Text>
      <Text font={round(11)} foregroundStyle={habit.color}>{habit.target > 1 ? `${count}/${habit.target}` : done ? "Done" : "To do"}</Text>
    </VStack>
  );
}

function useDay(date: Date) {
  const { habits, logs } = useHabits((s) => s);
  const weekStartsOn = useWeekStartsOn();
  const today = dayKey(date);
  const best = habits
    .map((habit) => ({ habit, ...streaks(habit, logs, today, weekStartsOn) }))
    .filter((s) => s.unit === "day")
    .sort((a, b) => b.current - a.current)[0];
  return {
    habits: habits.filter((h) => listedOn(h, logs, today, weekStartsOn)), all: habits, logs, today, weekStartsOn, best,
    progress: dayProgress(habits, logs, today, weekStartsOn),
  };
}

/** Sixteen weeks of days, brighter the more of them was done. */
function Months({ habits, logs, today, weekStartsOn }: { habits: Habit[]; logs: Logs; today: DayKey; weekStartsOn: ReturnType<typeof useWeekStartsOn> }) {
  const weeks = 16;
  const first = weekStartKey(addDayKeys(today, -7 * (weeks - 1)), weekStartsOn);
  const cells = Array.from({ length: weeks * 7 }, (_, i) => {
    const day = addDayKeys(first, i);
    return day > today ? -1 : dayProgress(habits, logs, day, weekStartsOn).fraction;
  });
  return (
    <Canvas frame={{ maxWidth: "infinity", maxHeight: "infinity" }} accessibilityLabel="The last four months" draw={(ctx, size) => {
      const step = Math.min((size.width + 3) / weeks, (size.height + 3) / 7);
      const left = size.width - step * weeks + 3;
      cells.forEach((fraction, i) => {
        if (fraction < 0) return;
        ctx.fillStyle = fraction <= 0 ? "#ffffff/8" : `#ff7a3d/${Math.round(22 + fraction * fraction * 78)}`;
        ctx.beginPath();
        ctx.roundRect(left + Math.floor(i / 7) * step, (i % 7) * step, step - 3, step - 3, 3.5);
        ctx.fill();
      });
    }} />
  );
}

function TodayWidget({ family, date }: WidgetProps) {
  const { habits, all, logs, today, weekStartsOn, best, progress } = useDay(date);

  if (family === "small") {
    return (
      <VStack spacing={10} colorScheme="dark" foregroundStyle="white" frame={{ maxWidth: "infinity", maxHeight: "infinity" }}>
        <ZStack>
          <Ring fraction={progress.fraction} color={FLAME} size={94} width={12} />
          <VStack spacing={-1}>
            <Image systemName="flame.fill" font={{ size: 17, weight: "bold" }} foregroundStyle={FLAME} />
            <Text font={round(30, "black")}>{best?.current ?? 0}</Text>
          </VStack>
        </ZStack>
        <HStack spacing={5}>
          {weekDays(today, weekStartsOn).map((day) => {
            const p = day > today ? 0 : dayProgress(all, logs, day, weekStartsOn).fraction;
            return (
              <VStack key={day} spacing={3} frame={{ maxWidth: "infinity" }}>
                <RoundedRectangle cornerRadius={4} fill={p > 0 ? (`${FLAME}/${Math.round(25 + p * 75)}` as "#fff") : "white/12"} frame={{ width: 13, height: 13 }} />
                <Text font={round(9)} opacity={day === today ? 1 : 0.55}>{weekdayName(parseDay(day).getDay(), "narrow")}</Text>
              </VStack>
            );
          })}
        </HStack>
      </VStack>
    );
  }

  const done = habits.filter((h) => doneOn(h, logs, today)).length;
  const header = (
    <HStack spacing={6}>
      <Text font={round(family === "large" ? 22 : 16, "heavy")}>{done === habits.length && done > 0 ? "All done today" : `${done} of ${habits.length} today`}</Text>
      <Spacer />
      <Image systemName="flame.fill" font={{ size: 13, weight: "bold" }} foregroundStyle={FLAME} />
      <Text font={round(14)}>{streakText(best?.current ?? 0, "day")}</Text>
    </HStack>
  );
  const rings = (
    <HStack alignment="top" spacing={6} frame={{ maxWidth: "infinity" }}>
      {habits.slice(0, 4).map((habit) => <HabitRing key={habit.id} habit={habit} logs={logs} today={today} size={family === "large" ? 62 : 54} />)}
    </HStack>
  );
  if (family === "medium") {
    return <VStack alignment="leading" spacing={9} colorScheme="dark" foregroundStyle="white" frame={{ ...fill, alignment: "leading" }}>{header}{rings}</VStack>;
  }
  return (
    <VStack alignment="leading" spacing={16} colorScheme="dark" foregroundStyle="white" frame={fill}>
      {header}
      {rings}
      <Months habits={all} logs={logs} today={today} weekStartsOn={weekStartsOn} />
    </VStack>
  );
}

export const widgets = defineWidgets({
  today: {
    render: TodayWidget,
    background: { gradient: ["#2a1a12", "#17110d"] },
    timeline: ({ now }) => [{ date: now }, { date: startOfTomorrow() }],
    actions: {
      check: ({ id }: { id: string }) => {
        const { habits, logs } = useHabits.getState();
        const habit = habits.find((h) => h.id === id);
        if (!habit) return;
        const today = dayKey(Date.now());
        const count = countOn(logs, id, today);
        // One more; a yes/no habit that's done goes back to not done.
        setCount(id, today, count >= habit.target && habit.target === 1 ? 0 : count + 1);
      },
    },
  },
});
