// The kitchen timers on the Lock Screen and in the Dynamic Island, as a Live
// Activity. The phone draws it from props ahead of time, so the countdown is
// a <Text date dateStyle="timer">, which ticks on its own.
import { useEffect } from "react";
import {
  HStack, VStack, Text, Image, Spacer,
  defineLiveActivities, startLiveActivity, updateLiveActivity, endLiveActivity, runningLiveActivities,
} from "swiftjsx";
import { useTimers, formatClock, type KitchenTimer } from "./timers";
import { ACCENT } from "./ui";

type Shown = Pick<KitchenTimer, "label" | "recipeName" | "endsAt" | "remaining" | "state">;
type Props = { timers: Shown[] };

function Clock({ timer, font }: { timer: Shown; font?: "title3" | "body" }) {
  if (timer.state === "running" && timer.endsAt) {
    return <Text date={timer.endsAt} dateStyle="timer" monospacedDigit font={font} fontWeight="semibold" />;
  }
  return (
    <Text monospacedDigit font={font} fontWeight="semibold" foregroundStyle={timer.state === "done" ? ACCENT : "secondary"}>
      {timer.state === "done" ? "Done" : formatClock(timer.remaining)}
    </Text>
  );
}

/** The soonest running timer (what the Dynamic Island shows). */
const soonest = (timers: Shown[]) =>
  timers.filter((t) => t.state === "running").sort((a, b) => (a.endsAt ?? 0) - (b.endsAt ?? 0))[0] ?? timers[0];

export const liveActivities = defineLiveActivities({
  timers: {
    render: ({ timers }: Props) => (
      <VStack alignment="leading" spacing={8}>
        {timers.map((timer, i) => (
          <HStack key={i} spacing={10}>
            <Image systemName={timer.state === "paused" ? "pause.circle.fill" : "timer"} foregroundStyle={ACCENT} font="title3" />
            <VStack alignment="leading" spacing={0}>
              <Text font="headline" lineLimit={1}>{timer.label}</Text>
              <Text font="caption" foregroundStyle="secondary" lineLimit={1}>{timer.recipeName}</Text>
            </VStack>
            <Spacer />
            <Clock timer={timer} font="title3" />
          </HStack>
        ))}
      </VStack>
    ),
    compactLeading: () => <Image systemName="timer" foregroundStyle={ACCENT} />,
    compactTrailing: ({ timers }: Props) => {
      const timer = soonest(timers);
      return timer ? <HStack frame={{ maxWidth: 56 }}><Clock timer={timer} /></HStack> : null;
    },
    minimal: () => <Image systemName="timer" foregroundStyle={ACCENT} />,
  },
});

// One activity for all the timers, started, redrawn and ended as they change.
let current: string | null = null;
let queue: Promise<void> = Promise.resolve();

function sync(shown: Shown[], done: Shown[]) {
  queue = queue
    .then(async () => {
      if (!shown.length) {
        if (current) await endLiveActivity(current, done.length ? { props: { timers: done } } : { dismiss: "now" });
        current = null;
        return;
      }
      if (current) {
        try {
          await updateLiveActivity(current, { timers: shown });
          return;
        } catch {
          current = null; // ended from the Lock Screen
        }
      }
      current = await startLiveActivity("timers", { timers: shown });
    })
    .catch((error) => console.warn("live activity:", error));
}

/** Mounted once at the app's root: keeps the Live Activity in step with the timers. */
export function useTimerActivity() {
  const timers = useTimers((s) => s.timers);
  const pick = (t: KitchenTimer): Shown => ({ label: t.label, recipeName: t.recipeName, endsAt: t.endsAt, remaining: Math.round(t.remaining), state: t.state });
  const shown = timers.filter((t) => t.state !== "done").slice(0, 3).map(pick);
  const done = timers.filter((t) => t.state === "done").slice(0, 3).map(pick);
  const key = JSON.stringify(shown);

  // After a relaunch: pick up the activity that's still showing.
  useEffect(() => {
    try {
      current = runningLiveActivities()[0]?.id ?? null;
    } catch {
      // Not in the gadg.at host (no Live Activities).
    }
  }, []);

  useEffect(() => {
    if (shown.length || current) sync(shown, done);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [key]);
}
