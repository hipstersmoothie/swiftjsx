// The Home Screen widget (manifest.json "widgets"): the activity rings, today's
// numbers, and on the large one, the week's steps against the goal.
import { VStack, HStack, Text, Image, Spacer, Chart, BarMark, RuleMark, defineWidgets, type WidgetProps } from "swiftjsx";
import { addHours, format, startOfTomorrow } from "date-fns";
import { getData, GOALS } from "./data";
import { ActivityRings, RING_LABELS } from "./ActivityRings";
import { int } from "./format";
import { mean } from "./model";

const round = (size: number, weight: "semibold" | "bold" | "heavy" | "black" = "bold") => ({ size, weight, design: "rounded" }) as const;
const STEPS = "#ff9f0a";

function ActivityWidget({ family }: WidgetProps) {
  const { days } = getData();
  const day = days[days.length - 1];
  const values = { move: day.energy, exercise: day.exercise, stand: day.stand };
  const rings = (size: number) => (
    <ActivityRings animateOnAppear={false} size={size} move={values.move / GOALS.move} exercise={values.exercise / GOALS.exercise} stand={values.stand / GOALS.stand} />
  );

  if (family === "small") {
    return (
      <VStack spacing={8} colorScheme="dark" foregroundStyle="white" frame={{ maxWidth: "infinity", maxHeight: "infinity" }}>
        {rings(100)}
        <HStack spacing={5}>
          <Image systemName="figure.walk" font={{ size: 13, weight: "bold" }} foregroundStyle={STEPS} />
          <Text font={round(16, "heavy")} monospacedDigit>{int(day.steps)}</Text>
        </HStack>
      </VStack>
    );
  }

  const today = (
    <HStack spacing={18} frame={{ maxWidth: "infinity", alignment: "leading" }}>
      {rings(family === "large" ? 132 : 124)}
      <VStack alignment="leading" spacing={5}>
        {RING_LABELS.map((ring) => (
          <VStack key={ring.key} alignment="leading" spacing={-2}>
            <Text font={round(12, "semibold")} opacity={0.75}>{ring.title}</Text>
            <HStack alignment="firstTextBaseline" spacing={3}>
              <Text font={round(23, "heavy")} foregroundStyle={ring.color} monospacedDigit>{values[ring.key]}</Text>
              <Text font={round(12)} foregroundStyle={ring.color} opacity={0.8}>{`/${GOALS[ring.key]} ${ring.unit}`}</Text>
            </HStack>
          </VStack>
        ))}
      </VStack>
    </HStack>
  );
  if (family === "medium") return <HStack colorScheme="dark" foregroundStyle="white" frame={{ maxWidth: "infinity", maxHeight: "infinity" }}>{today}</HStack>;

  const week = days.slice(-7);
  return (
    <VStack alignment="leading" spacing={14} colorScheme="dark" foregroundStyle="white" frame={{ maxWidth: "infinity", maxHeight: "infinity", alignment: "topLeading" }}>
      {today}
      <HStack alignment="firstTextBaseline" spacing={5}>
        <Text font={round(24, "black")} monospacedDigit>{int(day.steps)}</Text>
        <Text font={round(14)} foregroundStyle={STEPS}>steps</Text>
        <Spacer />
        <Text font={round(13, "semibold")} opacity={0.7}>{`${int(mean(week.map((d) => d.steps)))} a day`}</Text>
      </HStack>
      <Chart frame={{ maxWidth: "infinity", maxHeight: "infinity" }} yAxis="hidden" xAxis={{ values: week.map((d) => ({ value: addHours(d.date, 8), label: format(d.date, "EEEEE") })), gridlines: false, ticks: false }} legend="hidden">
        <RuleMark y={GOALS.steps} foregroundStyle="white/35" lineWidth={1} dash={[3, 4]} />
        {week.map((d, i) => (
          <BarMark key={i} x={d.date} xUnit="day" y={d.steps} cornerRadius={6} barWidthRatio={0.62} foregroundStyle={i === 6 ? STEPS : d.steps >= GOALS.steps ? "#ff9f0a/75" : "#ff9f0a/38"} />
        ))}
      </Chart>
    </VStack>
  );
}

export const widgets = defineWidgets({
  activity: {
    render: ActivityWidget,
    background: { gradient: ["#1a1b20", "#0a0a0c"] },
    timeline: ({ now }) => [{ date: now }, { date: startOfTomorrow() }],
  },
});
