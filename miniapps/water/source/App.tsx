import { useState } from "react";
import {
  Stage, BigNumber, Tally, RoundButton, Pill, HStack, Text, Spacer, useToday, haptic, celebrate, toast,
  startLiveActivity, endLiveActivity, runningLiveActivities,
} from "swiftjsx";
import { GOAL, addGlasses, inARow, look, useDays } from "./days";

export { widgets } from "./Widgets";
export { actions, liveActivities } from "./Extras";

export default function App() {
  const { glasses, streak, level } = useDays(useToday());
  const add = () => {
    const now = addGlasses(1);
    haptic(now === GOAL ? "success" : "medium");
    if (now === GOAL) celebrate();
  };
  const takeBack = () => {
    haptic("light");
    addGlasses(-1);
  };
  return (
    <Stage {...look} level={level} spacing={18}>
      <NextGlass />
      <Spacer />
      <BigNumber value={glasses} label={glasses >= GOAL ? "Goal reached!" : `of ${GOAL} glasses`} />
      <Tally value={glasses} total={GOAL} symbol="drop" />
      <Text font="subheadline" fontWeight="semibold" opacity={streak > 0 ? 0.9 : 0}>{inARow(streak)}</Text>
      <Spacer />
      <HStack spacing={28}>
        <RoundButton quiet systemImage="minus" label="Take one back" onPress={takeBack} disabled={glasses === 0} />
        <RoundButton systemImage="plus" label="Add a glass" onPress={add} />
        <Spacer frame={{ width: 54, height: 1 }} />
      </HStack>
    </Stage>
  );
}

const WAIT = 45; // minutes to the next glass

/** Starts (or stops) the countdown to the next glass on the Lock Screen and in the Dynamic Island. */
function NextGlass() {
  const [running, setRunning] = useState(() => runningLiveActivities()[0]);
  const toggle = async () => {
    haptic("selection");
    try {
      if (running) await endLiveActivity(running.id, { dismiss: "now" });
      else await startLiveActivity("next", { endsAt: Date.now() + WAIT * 60_000 });
      setRunning(runningLiveActivities()[0]);
    } catch {
      toast("Turn on Live Activities for gadg.at in Settings", { systemImage: "exclamationmark.circle" });
    }
  };
  if (!running) return <Pill systemImage="timer" label={`Next glass in ${WAIT} min`} onPress={() => void toggle()} />;
  return (
    <Pill systemImage="timer" label="Next glass in" onPress={() => void toggle()}>
      <Text date={running.props.endsAt} dateStyle="timer" monospacedDigit fontWeight="bold" />
    </Pill>
  );
}
