import { format as formatDate, subDays, startOfDay } from "date-fns";
import {
  Navigator, Screen, ScrollView, VStack, HStack, Text, Button, Chart, BarMark, Spacer,
  usePersistentState, useToday, haptic,
} from "swiftjsx";

// Day key ("2026-12-14") → count logged that day.
type Log = Record<string, number>;

const dayKey = (time: number) => formatDate(time, "yyyy-MM-dd");

function streak(log: Log, today: number) {
  let days = 0;
  while ((log[dayKey(subDays(today, days).getTime())] ?? 0) > 0) days++;
  return days;
}

export default function App() {
  const [log, setLog] = usePersistentState<Log>("log", {});
  const today = startOfDay(useToday()).getTime();
  const key = dayKey(today);
  const count = log[key] ?? 0;
  const week = Array.from({ length: 7 }, (_, i) => {
    const day = subDays(today, 6 - i).getTime();
    return { label: formatDate(day, "EEE"), value: log[dayKey(day)] ?? 0 };
  });
  return (
    <Navigator>
      <Screen title="Tracker">
        <ScrollView>
          <VStack spacing={20} padding={20}>
            <VStack spacing={4}>
              <Text font={{ size: 72, weight: "bold", design: "rounded" }} monospacedDigit>{count}</Text>
              <Text foregroundStyle="secondary">today · {streak(log, today)} day streak</Text>
            </VStack>
            <HStack spacing={12}>
              <Button title="Undo" systemImage="minus" buttonStyle="bordered"
                onPress={() => setLog({ ...log, [key]: Math.max(0, count - 1) })} />
              <Spacer />
              <Button title="Log one" systemImage="plus" buttonStyle="borderedProminent"
                onPress={() => { haptic("success"); setLog({ ...log, [key]: count + 1 }); }} />
            </HStack>
            <Chart frame={{ height: 180 }}>
              {week.map((d) => <BarMark key={d.label} x={d.label} y={d.value} foregroundStyle="blue" cornerRadius={4} />)}
            </Chart>
          </VStack>
        </ScrollView>
      </Screen>
    </Navigator>
  );
}
