import { HStack, Image, Spacer, Text, VStack, defineActions, defineLiveActivities } from "swiftjsx";
import { GOAL, addGlasses } from "./days";

// "Add a Glass with gadg.at" (Siri, Shortcuts, and a Control Center button).
export const actions = defineActions({
  add: () => {
    const glasses = addGlasses(1);
    return glasses >= GOAL ? `That's ${glasses}. Goal reached!` : `That's ${glasses} of ${GOAL} today.`;
  },
});

type Next = { endsAt: number };

// The countdown on the Lock Screen and in the Dynamic Island.
export const liveActivities = defineLiveActivities({
  next: {
    render: ({ endsAt }: Next) => (
      <HStack spacing={12}>
        <Image systemName="drop.fill" font="title" foregroundStyle={{ gradient: ["#7dd3fc", "#0ea5e9"] }} />
        <VStack alignment="leading" spacing={0}>
          <Text font="headline">Next glass</Text>
          <Text font="caption" foregroundStyle="secondary">Small sips count</Text>
        </VStack>
        <Spacer />
        <Text date={endsAt} dateStyle="timer" monospacedDigit font={{ size: 30, weight: "heavy", design: "rounded" }} textAlignment="trailing" />
      </HStack>
    ),
    compactLeading: () => <Image systemName="drop.fill" foregroundStyle="#7dd3fc" />,
    compactTrailing: ({ endsAt }: Next) => <Text date={endsAt} dateStyle="timer" monospacedDigit fontWeight="bold" foregroundStyle="#7dd3fc" frame={{ width: 52 }} />,
  },
});
