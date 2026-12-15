import { format as formatDate, subDays, startOfDay } from "date-fns";
import {
  Navigator, Screen, ScrollView, VStack, HStack, Text, Button, Chart, BarMark, Spacer,
  useCollection, useToday, haptic,
} from "swiftjsx";

// One "day" record per day (manifest.json "data"), its id the day key ("2026-12-14").
type Log = Record<string, number>;

const dayKey = (time: number) => formatDate(time, "yyyy-MM-dd");

function streak(log: Log, today: number) {
  let days = 0;
  while ((log[dayKey(subDays(today, days).getTime())] ?? 0) > 0) days++;
  return days;
}

export default function App() {
  const days = useCollection("day");
  const log: Log = Object.fromEntries(days.items.map((d) => [d.id, d.value.count]));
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
                onPress={() => days.put(key, { count: Math.max(0, count - 1) })} />
              <Spacer />
              <Button title="Log one" systemImage="plus" buttonStyle="borderedProminent"
                onPress={() => { haptic("success"); days.put(key, { count: count + 1 }); }} />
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
