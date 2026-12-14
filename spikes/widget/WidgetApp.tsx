// A widget-sized app: what a guest's widget timeline entry might render.
import { render, VStack, HStack, Text, Image, Spacer, ProgressRing } from "swiftjsx";

const habits = [
  { name: "Read", done: 4, goal: 5, icon: "book.fill" },
  { name: "Run", done: 2, goal: 3, icon: "figure.run" },
  { name: "Water", done: 6, goal: 8, icon: "drop.fill" },
];

function Widget() {
  return (
    <VStack alignment="leading" spacing={8} padding={12}>
      <HStack>
        <Text font="headline">Habits</Text>
        <Spacer />
        <Text font="caption" foregroundStyle="secondary">Today</Text>
      </HStack>
      {habits.map((h) => (
        <HStack key={h.name} spacing={8}>
          <Image systemName={h.icon} foregroundStyle="orange" />
          <Text font="subheadline">{h.name}</Text>
          <Spacer />
          <ProgressRing value={h.done / h.goal} />
          <Text font="caption" foregroundStyle="secondary">{`${h.done}/${h.goal}`}</Text>
        </HStack>
      ))}
    </VStack>
  );
}

render(<Widget />);
