# Charts

Swift Charts: a `<Chart>` with marks as children. Give it a frame height.

```tsx
import { Chart, BarMark, LineMark, VStack, Text } from "swiftjsx";

const steps = [
  { day: "Mon", value: 6200 }, { day: "Tue", value: 8100 }, { day: "Wed", value: 4300 },
  { day: "Thu", value: 9900 }, { day: "Fri", value: 7600 },
];

export default function App() {
  return (
    <VStack alignment="leading" spacing={16} padding={16}>
      <Text font="headline">Steps</Text>
      <Chart frame={{ height: 220 }} yAxis={{ format: "compact" }}>
        {steps.map((s) => <BarMark key={s.day} x={s.day} y={s.value} foregroundStyle="green" cornerRadius={4} />)}
      </Chart>
      <Chart frame={{ height: 160 }}>
        {steps.map((s) => <LineMark key={s.day} x={s.day} y={s.value} />)}
      </Chart>
    </VStack>
  );
}
```

- Marks: `BarMark`, `LineMark`, `AreaMark`, `PointMark`, `RuleMark`, `RectangleMark`. `x` can be a category, a number or a Date (with `xUnit: "day"`).
- `series="Name"` groups marks into lines or stacked bars; `seriesColors={{ Name: "blue" }}` on the Chart.
- Axes: `xAxis`/`yAxis` = "hidden" or `{ format, stride, values }`. `yDomain={[0, 100]}`.
